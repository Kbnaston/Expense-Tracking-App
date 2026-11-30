import { createHash } from "node:crypto";
import { SignJWT, exportJWK, importPKCS8 } from "jose";
import request from "supertest";
import { beforeEach, describe, expect, it } from "vitest";
import { fakeTransaction, makeTestApp, plaidError, webhookKeys } from "./helpers.js";

describe("plaid", () => {
  let t: ReturnType<typeof makeTestApp>;
  let authz: Record<string, string>;

  beforeEach(async () => {
    t = makeTestApp();
    const res = await request(t.app).post("/auth/register").send({ email: "a@example.com", password: "a long enough password" });
    authz = { Authorization: `Bearer ${res.body.tokens.accessToken}` };
  });

  const link = () =>
    request(t.app).post("/plaid/exchange").set(authz).send({ publicToken: "public-sandbox-1", institutionName: "Chase" });

  it("creates a read-only link token for the signed-in user", async () => {
    const res = await request(t.app).post("/plaid/link-token").set(authz).send({});
    expect(res.body.linkToken).toBe("link-sandbox-123");
    expect(t.plaid.createLinkToken).toHaveBeenCalledWith({ userId: expect.any(String), accessToken: undefined });
  });

  it("encrypts the access token and never returns it", async () => {
    expect((await link()).status).toBe(201);
    const row = t.db.prepare("SELECT access_token_enc FROM plaid_items").get() as { access_token_enc: string };
    expect(row.access_token_enc).not.toContain("access-sandbox-secret");
    const items = await request(t.app).get("/plaid/items").set(authz);
    expect(JSON.stringify(items.body)).not.toContain("access-sandbox");
    expect(items.body.items[0]).toMatchObject({ itemId: "item_1", institutionName: "Chase", status: "active" });
  });

  it("returns normalized accounts", async () => {
    await link();
    const res = await request(t.app).get("/plaid/accounts").set(authz);
    expect(res.body.accounts[0]).toMatchObject({ id: "acc_1", mask: "0000", currentBalance: 1200.5, institutionName: "Chase" });
  });

  it("syncs from the device's cursor and paginates", async () => {
    await link();
    t.plaid.syncTransactions
      .mockResolvedValueOnce({ added: [fakeTransaction("t1")], modified: [], removed: [], next_cursor: "c1", has_more: true, accounts: [] })
      .mockResolvedValueOnce({
        added: [fakeTransaction("t2", -1000)],
        modified: [],
        removed: [{ transaction_id: "t0" }],
        next_cursor: "c2",
        has_more: false,
        accounts: [],
      });
    const res = await request(t.app).post("/plaid/transactions/sync").set(authz).send({ cursors: { item_1: "c0" } });
    expect(t.plaid.syncTransactions).toHaveBeenNthCalledWith(1, "access-sandbox-secret", "c0");
    const item = res.body.items[0];
    expect(item.nextCursor).toBe("c2");
    expect(item.added.map((x: { id: string }) => x.id)).toEqual(["t1", "t2"]);
    expect(item.removed).toEqual(["t0"]);
    expect(item.added[0]).toMatchObject({ category: "FOOD_AND_DRINK", merchantName: "Blue Bottle", datetime: "2026-11-19T15:04:05Z" });
  });

  it("restarts pagination when Plaid reports a mutation", async () => {
    await link();
    t.plaid.syncTransactions
      .mockRejectedValueOnce(plaidError("TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION"))
      .mockResolvedValueOnce({ added: [], modified: [], removed: [], next_cursor: "c9", has_more: false, accounts: [] });
    const res = await request(t.app).post("/plaid/transactions/sync").set(authz).send({});
    expect(res.body.items[0].nextCursor).toBe("c9");
  });

  it("flags connections that need the user to sign in to their bank again", async () => {
    await link();
    t.plaid.syncTransactions.mockRejectedValueOnce(plaidError("ITEM_LOGIN_REQUIRED"));
    const res = await request(t.app).post("/plaid/transactions/sync").set(authz).send({ cursors: { item_1: "c5" } });
    expect(res.body.items[0]).toMatchObject({ status: "login_required", nextCursor: "c5" });
    const items = await request(t.app).get("/plaid/items").set(authz);
    expect(items.body.items[0].status).toBe("login_required");
  });

  it("isolates users from each other's connections", async () => {
    await link();
    const other = await request(t.app).post("/auth/register").send({ email: "b@example.com", password: "another long password" });
    const otherAuth = { Authorization: `Bearer ${other.body.tokens.accessToken}` };
    expect((await request(t.app).get("/plaid/items").set(otherAuth)).body.items).toEqual([]);
    expect((await request(t.app).delete("/plaid/items/item_1").set(otherAuth)).status).toBe(404);
  });

  it("unlinks a connection at Plaid", async () => {
    await link();
    expect((await request(t.app).delete("/plaid/items/item_1").set(authz)).status).toBe(204);
    expect(t.plaid.removeItem).toHaveBeenCalledWith("access-sandbox-secret");
  });

  describe("webhook", () => {
    const { privateKey, publicKey } = webhookKeys();

    async function signedRequest(body: object, tamper = false) {
      const raw = JSON.stringify(body);
      const jwk = await exportJWK(publicKey);
      t.plaid.getWebhookVerificationKey.mockResolvedValue({ ...jwk, alg: "ES256", kid: "k1", expired_at: null });
      const key = await importPKCS8(privateKey.export({ type: "pkcs8", format: "pem" }).toString(), "ES256");
      const jwt = await new SignJWT({ request_body_sha256: createHash("sha256").update(raw).digest("hex") })
        .setProtectedHeader({ alg: "ES256", kid: "k1" })
        .setIssuedAt()
        .sign(key);
      return request(t.app)
        .post("/plaid/webhook")
        .set("Content-Type", "application/json")
        .set("Plaid-Verification", jwt)
        .send(tamper ? raw.replace("item_1", "item_X") : raw);
    }

    it("accepts a correctly signed webhook and marks the item for sync", async () => {
      await link();
      t.db.prepare("UPDATE plaid_items SET needs_sync = 0").run();
      const res = await signedRequest({ webhook_type: "TRANSACTIONS", webhook_code: "SYNC_UPDATES_AVAILABLE", item_id: "item_1" });
      expect(res.status).toBe(200);
      expect(t.db.prepare("SELECT needs_sync FROM plaid_items").get()).toEqual({ needs_sync: 1 });
    });

    it("rejects unsigned or tampered webhooks", async () => {
      const unsigned = await request(t.app).post("/plaid/webhook").set("Content-Type", "application/json").send("{}");
      expect(unsigned.status).toBe(401);
      const tampered = await signedRequest({ webhook_type: "ITEM", webhook_code: "ERROR", item_id: "item_1" }, true);
      expect(tampered.status).toBe(401);
    });
  });
});
