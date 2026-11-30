import { z } from "zod";

const hex32 = z
  .string()
  .regex(/^[0-9a-fA-F]{64}$/, "must be 32 random bytes as 64 hex chars (openssl rand -hex 32)");

const schema = z.object({
  NODE_ENV: z.enum(["development", "test", "production"]).default("development"),
  PORT: z.coerce.number().int().positive().default(8080),
  DATABASE_PATH: z.string().default("./data/budget.db"),
  JWT_SECRET: hex32,
  ENCRYPTION_KEY: hex32,
  PLAID_CLIENT_ID: z.string().default(""),
  PLAID_SECRET: z.string().default(""),
  PLAID_ENV: z.enum(["sandbox", "production"]).default("sandbox"),
  PLAID_WEBHOOK_URL: z.string().url().optional().or(z.literal("").transform(() => undefined)),
  PLAID_REDIRECT_URI: z.string().url().optional().or(z.literal("").transform(() => undefined)),
  // Comma-separated OAuth client IDs whose Google ID tokens are accepted (your iOS client ID).
  GOOGLE_CLIENT_IDS: z
    .string()
    .default("")
    .transform((v) => v.split(",").map((id) => id.trim()).filter(Boolean)),
  APP_NAME: z.string().max(30).default("Budget"),
  TRUST_PROXY: z.coerce.number().int().min(0).default(0),
});

export type Config = z.infer<typeof schema>;

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const parsed = schema.safeParse(env);
  if (!parsed.success) {
    const issues = parsed.error.issues.map((i) => `  ${i.path.join(".")}: ${i.message}`).join("\n");
    throw new Error(`Invalid server configuration:\n${issues}`);
  }
  const config = parsed.data;
  if (config.NODE_ENV === "production" && (!config.PLAID_CLIENT_ID || !config.PLAID_SECRET)) {
    throw new Error("PLAID_CLIENT_ID and PLAID_SECRET are required in production");
  }
  return config;
}
