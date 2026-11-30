import { randomBytes } from "node:crypto";
import { describe, expect, it } from "vitest";
import { SecretBox } from "../src/crypto.js";

describe("SecretBox", () => {
  const box = new SecretBox(randomBytes(32).toString("hex"));

  it("round-trips and never stores plaintext", () => {
    const sealed = box.seal("access-sandbox-abc", "user-1");
    expect(sealed).not.toContain("access-sandbox-abc");
    expect(box.open(sealed, "user-1")).toBe("access-sandbox-abc");
  });

  it("uses a fresh IV each time", () => {
    expect(box.seal("x")).not.toBe(box.seal("x"));
  });

  it("rejects tampering and the wrong owner", () => {
    const sealed = box.seal("secret", "user-1");
    expect(() => box.open(sealed, "user-2")).toThrow();
    const parts = sealed.split(".");
    parts[3] = Buffer.from("tampered").toString("base64url");
    expect(() => box.open(parts.join("."), "user-1")).toThrow();
  });

  it("rejects a short key", () => {
    expect(() => new SecretBox("abcd")).toThrow();
  });
});
