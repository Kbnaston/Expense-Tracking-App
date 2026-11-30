import { createApp } from "./app.js";
import { loadConfig } from "./config.js";
import { createContext } from "./context.js";
import { openDatabase } from "./db.js";
import { createPlaidGateway } from "./plaid/gateway.js";

try {
  process.loadEnvFile(".env");
} catch {
  // No .env file: rely on the real environment (e.g. container secrets).
}
const config = loadConfig();
const db = openDatabase(config.DATABASE_PATH);
const app = createApp(createContext(config, db, createPlaidGateway(config)));

const server = app.listen(config.PORT, () => {
  console.log(`Budget API listening on :${config.PORT} (${config.NODE_ENV}, Plaid ${config.PLAID_ENV})`);
});

for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.on(signal, () => {
    server.close(() => {
      db.close();
      process.exit(0);
    });
  });
}
