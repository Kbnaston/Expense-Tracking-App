import request from "supertest";
import { beforeEach, describe, expect, it } from "vitest";
import { currentTotp } from "../src/auth/totp.js";
import { createGoogleVerifier } from "../src/auth/google.js";
import { makeTestApp } from "./helpers.js";

const token = (sub: string, email: string, verified = true) =>
  `google|${sub}|${email}|${verified ? "verified" : "unverified"}`;

describe("sign in with Google", () => {
  let t: ReturnType<typeof makeTestApp>;
  beforeEach(() => {
    t = makeTestApp();
  });

  const google = (idToken: string) => request(t.app).post("/auth/google").send({ idToken });

  it("creates an account on first sign-in, then signs in to the same account", async () => {
    const first = await google(token("g-123", "sam@gmail.com"));
    expect(first.status).toBe(201);
    expect(first.body.tokens.accessToken).toBeTruthy();

    const again = await google(token("g-123", "sam@gmail.com"));
    expect(again.status).toBe(200);
    expect((t.db.prepare("SELECT COUNT(*) AS n FROM users").get() as { n: number }).n).toBe(1);

    const me = await request(t.app).get("/me").set("Authorization", `Bearer ${again.body.tokens.accessToken}`);
    expect(me.body).toMatchObject({ email: "sam@gmail.com", hasPassword: false, googleLinked: true });
  });

  it("links to an existing email account instead of creating a duplicate", async () => {
    await request(t.app).post("/auth/register").send({ email: "sam@gmail.com", password: "correct horse battery staple" });
    const res = await google(token("g-123", "sam@gmail.com"));
    expect(res.status).toBe(200);
    expect((t.db.prepare("SELECT COUNT(*) AS n FROM users").get() as { n: number }).n).toBe(1);
    // The password still works too.
    const login = await request(t.app)
      .post("/auth/login")
      .send({ email: "sam@gmail.com", password: "correct horse battery staple" });
    expect(login.status).toBe(200);
  });

  it("rejects unverified emails, invalid tokens and a second Google account for one email", async () => {
    expect((await google(token("g-1", "a@example.com", false))).status).toBe(403);
    expect((await google("not-a-google-token-at-all")).status).toBe(401);
    await google(token("g-1", "b@example.com"));
    expect((await google(token("g-2", "b@example.com"))).status).toBe(409);
  });

  it("tells Google-only accounts to use Google instead of a password", async () => {
    await google(token("g-1", "c@example.com"));
    const res = await request(t.app).post("/auth/login").send({ email: "c@example.com", password: "anything at all" });
    expect(res.status).toBe(401);
    expect(res.body.error).toBe("use_google");
  });

  it("still requires two-factor when it's on", async () => {
    const signup = await google(token("g-1", "d@example.com"));
    const authz = { Authorization: `Bearer ${signup.body.tokens.accessToken}` };
    const setup = await request(t.app).post("/auth/mfa/setup").set(authz);
    await request(t.app).post("/auth/mfa/enable").set(authz).send({ code: currentTotp(setup.body.secret) });

    const res = await google(token("g-1", "d@example.com"));
    expect(res.body.mfaRequired).toBe(true);
    expect(res.body.tokens).toBeUndefined();
  });

  it("lets a Google-only account delete itself by confirming with Google", async () => {
    const signup = await google(token("g-1", "e@example.com"));
    const authz = { Authorization: `Bearer ${signup.body.tokens.accessToken}` };
    const wrong = await request(t.app).delete("/me").set(authz).send({ googleIdToken: token("g-OTHER", "x@example.com") });
    expect(wrong.status).toBe(401);
    const noProof = await request(t.app).delete("/me").set(authz).send({ password: "" });
    expect(noProof.status).toBe(401);
    const ok = await request(t.app).delete("/me").set(authz).send({ googleIdToken: token("g-1", "e@example.com") });
    expect(ok.status).toBe(204);
    expect((t.db.prepare("SELECT COUNT(*) AS n FROM users").get() as { n: number }).n).toBe(0);
  });

  it("returns a clear error when the server has no Google client ID", async () => {
    await expect(createGoogleVerifier([]).verify("x".repeat(40))).rejects.toMatchObject({ status: 503 });
  });
});
