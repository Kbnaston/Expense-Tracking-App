import request from "supertest";
import { beforeEach, describe, expect, it } from "vitest";
import { makeTestApp } from "./helpers.js";

const PASSWORD = "correct horse battery staple";

describe("saved app data", () => {
  let t: ReturnType<typeof makeTestApp>;
  beforeEach(() => {
    t = makeTestApp();
  });

  const signUp = async (email = "alex@example.com") => {
    const res = await request(t.app).post("/auth/register").send({ email, password: PASSWORD });
    return `Bearer ${res.body.tokens.accessToken}`;
  };

  const snapshot = { accounts: [{ id: "a1", name: "Everyday", balance: "1234.56" }], transactions: [] };

  it("needs a signed-in user", async () => {
    expect((await request(t.app).get("/me/data")).status).toBe(401);
    expect((await request(t.app).put("/me/data").send({ baseVersion: 0, data: snapshot })).status).toBe(401);
  });

  it("starts empty, then saves and returns the snapshot", async () => {
    const auth = await signUp();
    expect((await request(t.app).get("/me/data").set("Authorization", auth)).status).toBe(204);
    expect((await request(t.app).get("/me/data/status").set("Authorization", auth)).body.version).toBe(0);

    const put = await request(t.app).put("/me/data").set("Authorization", auth).send({ baseVersion: 0, device: "iPhone", data: snapshot });
    expect(put.status).toBe(200);
    expect(put.body.version).toBe(1);

    const got = await request(t.app).get("/me/data").set("Authorization", auth);
    expect(got.body).toMatchObject({ version: 1, device: "iPhone", data: snapshot });
    expect((await request(t.app).get("/me/data/status").set("Authorization", auth)).body).toMatchObject({ version: 1, device: "iPhone" });
  });

  it("stores the snapshot encrypted", async () => {
    const auth = await signUp();
    await request(t.app).put("/me/data").set("Authorization", auth).send({ baseVersion: 0, data: snapshot });
    const row = t.db.prepare("SELECT data_enc FROM user_data").get() as { data_enc: string };
    expect(row.data_enc.startsWith("v1.")).toBe(true);
    expect(row.data_enc).not.toContain("Everyday");
  });

  it("rejects an upload based on an older version", async () => {
    const auth = await signUp();
    await request(t.app).put("/me/data").set("Authorization", auth).send({ baseVersion: 0, data: snapshot });
    const stale = await request(t.app).put("/me/data").set("Authorization", auth).send({ baseVersion: 0, data: { accounts: [] } });
    expect(stale.status).toBe(409);
    expect(stale.body.version).toBe(1);
    const next = await request(t.app).put("/me/data").set("Authorization", auth).send({ baseVersion: 1, data: { accounts: [] } });
    expect(next.body.version).toBe(2);
  });

  it("keeps each user's data separate", async () => {
    const alex = await signUp("alex@example.com");
    const sam = await signUp("sam@example.com");
    await request(t.app).put("/me/data").set("Authorization", alex).send({ baseVersion: 0, data: snapshot });
    expect((await request(t.app).get("/me/data").set("Authorization", sam)).status).toBe(204);
  });

  it("accepts snapshots larger than other requests", async () => {
    const auth = await signUp();
    const big = { transactions: Array.from({ length: 5000 }, (_, i) => ({ id: `t${i}`, merchant: "Corner Cafe", amount: "4.50" })) };
    const put = await request(t.app).put("/me/data").set("Authorization", auth).send({ baseVersion: 0, data: big });
    expect(put.status).toBe(200);
  });

  it("is included in the account export, and removed by delete", async () => {
    const auth = await signUp();
    await request(t.app).put("/me/data").set("Authorization", auth).send({ baseVersion: 0, data: snapshot });
    const exported = await request(t.app).get("/me/export").set("Authorization", auth);
    expect(exported.body.appData).toEqual(snapshot);

    expect((await request(t.app).delete("/me/data").set("Authorization", auth)).status).toBe(204);
    expect((await request(t.app).get("/me/data").set("Authorization", auth)).status).toBe(204);
  });

  it("is erased with the account", async () => {
    const auth = await signUp();
    await request(t.app).put("/me/data").set("Authorization", auth).send({ baseVersion: 0, data: snapshot });
    await request(t.app).delete("/me").set("Authorization", auth).send({ password: PASSWORD });
    expect(t.db.prepare("SELECT COUNT(*) AS n FROM user_data").get()).toEqual({ n: 0 });
  });
});
