import { PlaidClient, PlaidEnvironment, PlaidError, type Plaid } from "plaid";
import type { Config } from "../config.js";

/**
 * The subset of Plaid the app uses. Only the read-only "transactions" product is
 * requested, so the app can never move money or initiate payments.
 */
export interface PlaidGateway {
  createLinkToken(input: { userId: string; accessToken?: string }): Promise<{ linkToken: string; expiration: string }>;
  exchangePublicToken(publicToken: string): Promise<{ accessToken: string; itemId: string }>;
  getAccounts(accessToken: string): Promise<Plaid.AccountBase[]>;
  syncTransactions(accessToken: string, cursor?: string): Promise<Plaid.TransactionsSyncResponse>;
  removeItem(accessToken: string): Promise<void>;
  getWebhookVerificationKey(keyId: string): Promise<Plaid.JwkPublicKey>;
}

/** Extracts Plaid's machine-readable error code (e.g. ITEM_LOGIN_REQUIRED). */
export function plaidErrorCode(err: unknown): string | undefined {
  if (err instanceof PlaidError && err.body && typeof err.body === "object") {
    const code = (err.body as { error_code?: unknown }).error_code;
    return typeof code === "string" ? code : undefined;
  }
  if (err && typeof err === "object" && "plaidErrorCode" in err) return String((err as { plaidErrorCode: unknown }).plaidErrorCode);
  return undefined;
}

export function createPlaidGateway(config: Config): PlaidGateway {
  const client = new PlaidClient({
    environment: config.PLAID_ENV === "production" ? PlaidEnvironment.Production : PlaidEnvironment.Sandbox,
    clientId: config.PLAID_CLIENT_ID,
    secret: config.PLAID_SECRET,
    timeoutInSeconds: 30,
    maxRetries: 2,
  });

  return {
    async createLinkToken({ userId, accessToken }) {
      const res = await client.link.createToken({
        client_name: config.APP_NAME,
        language: "en",
        country_codes: ["US", "CA"],
        user: { client_user_id: userId },
        // Update mode (re-authenticate an existing connection) passes the access token and no products.
        ...(accessToken
          ? { access_token: accessToken }
          : { products: ["transactions"], transactions: { days_requested: 730 } }),
        ...(config.PLAID_WEBHOOK_URL ? { webhook: config.PLAID_WEBHOOK_URL } : {}),
        ...(config.PLAID_REDIRECT_URI ? { redirect_uri: config.PLAID_REDIRECT_URI } : {}),
      } as Plaid.LinkTokenCreateRequest);
      return { linkToken: res.link_token, expiration: res.expiration };
    },
    async exchangePublicToken(publicToken) {
      const res = await client.item.exchangePublicToken({ public_token: publicToken });
      return { accessToken: res.access_token, itemId: res.item_id };
    },
    async getAccounts(accessToken) {
      return (await client.accounts.get({ access_token: accessToken })).accounts;
    },
    async syncTransactions(accessToken, cursor) {
      return client.transactions.sync({
        access_token: accessToken,
        ...(cursor ? { cursor } : {}),
        count: 500,
        options: { include_personal_finance_category: true },
      } as Plaid.TransactionsSyncRequest);
    },
    async removeItem(accessToken) {
      await client.item.remove({ access_token: accessToken });
    },
    async getWebhookVerificationKey(keyId) {
      return (await client.webhook.getVerificationKey({ key_id: keyId })).key;
    },
  };
}
