import request from "supertest";
import { beforeEach, describe, expect, it } from "vitest";
import { currentTotp } from "../src/auth/totp.js";
import { makeTestApp } from "./helpers.js";

const EMAIL = "alex@example.com";
const PASSWORD = "correct horse battery staple";

describe("auth", () => {
  let t: ReturnType<typeof makeTestApp>;
  beforeEach(() => {
    t = makeTestApp();
  });

  const register = () => request(t.app).post("/auth/register").send({ email: EMAIL, password: PASSWORD });

  it("registers, rejects duplicates and weak passwords", async () => {
    const res = await register();
    expect(res.status).toBe(201);
    expect(res.body.tokens.accessToken).toBeTruthy();
    expect((await register()).status).toBe(409);
    const weak = await request(t.app).post("/auth/register").send({ email: "b@example.com", password: "short" });
    expect(weak.status).toBe(400);
    expect(weak.body.message).toMatch(/12 characters/);
  });

  it("stores only an argon2id hash", async () => {
    await register();
    const row = t.db.prepare("SELECT password_hash FROM users").get() as { password_hash: string };
    expect(row.password_hash.startsWith("$argon2id$")).toBe(true);
  });

  it("logs in case-insensitively and rejects bad passwords generically", async () => {
    await register();
    const ok = await request(t.app).post("/auth/login").send({ email: "ALEX@example.com", password: PASSWORD });
    expect(ok.status).toBe(200);
    const bad = await request(t.app).post("/auth/login").send({ email: EMAIL, password: "wrong password!!" });
    const unknown = await request(t.app).post("/auth/login").send({ email: "nobody@example.com", password: "x" });
    expect(bad.status).toBe(401);
    expect(unknown.status).toBe(401);
    expect(bad.body.message).toBe(unknown.body.message);
  });

  it("locks the account after 5 failures", async () => {
    await register();
    for (let i = 0; i < 5; i++) await request(t.app).post("/auth/login").send({ email: EMAIL, password: "nope nope nope" });
    const res = await request(t.app).post("/auth/login").send({ email: EMAIL, password: PASSWORD });
    expect(res.status).toBe(423);
  });

  it("rotates refresh tokens and revokes the family on reuse", async () => {
    const { refreshToken } = (await register()).body.tokens;
    const first = await request(t.app).post("/auth/refresh").send({ refreshToken });
    expect(first.status).toBe(200);
    // Replaying the old token signals theft: everything in the family dies.
    expect((await request(t.app).post("/auth/refresh").send({ refreshToken })).status).toBe(401);
    expect((await request(t.app).post("/auth/refresh").send({ refreshToken: first.body.refreshToken })).status).toBe(401);
  });

  it("requires an access token for protected routes", async () => {
    expect((await request(t.app).get("/me")).status).toBe(401);
    expect((await request(t.app).get("/me").set("Authorization", "Bearer garbage")).status).toBe(401);
  });

  it("enrols TOTP, requires it at login, blocks replay, and accepts a recovery code once", async () => {
    const { accessToken } = (await register()).body.tokens;
    const authz = { Authorization: `Bearer ${accessToken}` };

    const setup = await request(t.app).post("/auth/mfa/setup").set(authz);
    expect(setup.body.otpauthUrl).toMatch(/^otpauth:\/\/totp\//);
    const secret: string = setup.body.secret;

    expect((await request(t.app).post("/auth/mfa/enable").set(authz).send({ code: "000000" })).status).toBe(401);
    const enable = await request(t.app).post("/auth/mfa/enable").set(authz).send({ code: currentTotp(secret) });
    expect(enable.status).toBe(200);
    expect(enable.body.recoveryCodes).toHaveLength(10);

    const stored = t.db.prepare("SELECT totp_secret_enc FROM users").get() as { totp_secret_enc: string };
    expect(stored.totp_secret_enc).not.toContain(secret);

    const login = await request(t.app).post("/auth/login").send({ email: EMAIL, password: PASSWORD });
    expect(login.body.mfaRequired).toBe(true);
    expect(login.body.tokens).toBeUndefined();

    // The code used to enable 2FA cannot be replayed to sign in.
    const replay = await request(t.app).post("/auth/mfa/verify").send({ mfaToken: login.body.mfaToken, code: currentTotp(secret) });
    expect(replay.status).toBe(401);

    const recovery = enable.body.recoveryCodes[0];
    const viaRecovery = await request(t.app).post("/auth/mfa/verify").send({ mfaToken: login.body.mfaToken, code: recovery });
    expect(viaRecovery.status).toBe(200);
    expect(viaRecovery.body.tokens.accessToken).toBeTruthy();
    const again = await request(t.app).post("/auth/mfa/verify").send({ mfaToken: login.body.mfaToken, code: recovery });
    expect(again.status).toBe(401);
  });

  it("does not accept an MFA token as an access token", async () => {
    const { accessToken } = (await register()).body.tokens;
    const setup = await request(t.app).post("/auth/mfa/setup").set({ Authorization: `Bearer ${accessToken}` });
    await request(t.app)
      .post("/auth/mfa/enable")
      .set({ Authorization: `Bearer ${accessToken}` })
      .send({ code: currentTotp(setup.body.secret) });
    const login = await request(t.app).post("/auth/login").send({ email: EMAIL, password: PASSWORD });
    const res = await request(t.app).get("/me").set({ Authorization: `Bearer ${login.body.mfaToken}` });
    expect(res.status).toBe(401);
  });

  it("deletes the account, removing bank connections at Plaid", async () => {
    const { accessToken } = (await register()).body.tokens;
    const authz = { Authorization: `Bearer ${accessToken}` };
    await request(t.app).post("/plaid/exchange").set(authz).send({ publicToken: "public-sandbox-1" });
    expect((await request(t.app).delete("/me").set(authz).send({ password: "wrong" })).status).toBe(401);
    expect((await request(t.app).delete("/me").set(authz).send({ password: PASSWORD })).status).toBe(204);
    expect(t.plaid.removeItem).toHaveBeenCalledWith("access-sandbox-secret");
    expect(t.db.prepare("SELECT COUNT(*) AS n FROM plaid_items").get()).toEqual({ n: 0 });
    expect((await request(t.app).get("/me").set(authz)).status).toBe(401);
  });
});
