import "server-only";

import { createCipheriv, createDecipheriv, createHash, randomBytes } from "node:crypto";
import { authConfig } from "./config";

const keyRefPattern = /^[A-Za-z0-9_-]{1,100}$/;
const digestPattern = /^[a-f0-9]{64}$/;
const tokenPattern = /^[A-Za-z0-9_-]{43}$/;
const localSender = "TradeCortex <invites@example.test>";

type DeliveryPayload = { setupUrl: string; from: string; subject: string; text: string };

function encryptionKey(ref: string) {
  if (!keyRefPattern.test(ref)) return null;
  const raw = process.env.TC_INVITATION_KEYS;
  if (!raw) return null;
  try {
    const keys: unknown = JSON.parse(raw);
    if (!keys || typeof keys !== "object" || !Object.hasOwn(keys, ref)) return null;
    const key = (keys as Record<string, unknown>)[ref];
    return typeof key === "string" && /^[a-fA-F0-9]{64}$/.test(key) ? Buffer.from(key, "hex") : null;
  } catch {
    return null;
  }
}

function context(ref: string, digest: string) {
  return Buffer.from(JSON.stringify(["tradecortex-invitation-v1", ref, digest]));
}

function tokenDigest(token: string) {
  return createHash("sha256").update(token, "ascii").digest("hex");
}

export function createInvitation() {
  const config = authConfig();
  const environment = process.env.TC_ENV ?? "local";
  const ref = process.env.TC_INVITATION_KEY_REF;
  const sender = process.env.TC_INVITE_FROM?.trim() || (environment === "local" ? localSender : "");
  const duration = process.env.TC_INVITATION_VALID_SECONDS ?? (environment === "production" ? "" : "259200");
  const validity = /^\d{3,6}$/.test(duration) ? Number(duration) : 0;
  const key = ref ? encryptionKey(ref) : null;
  if (!config || !ref || !key || !sender || sender.length > 320 || /[\r\n]/.test(sender)
    || validity < 900 || validity > 604800) return null;

  const token = randomBytes(32).toString("base64url");
  const digest = tokenDigest(token);
  const setupUrl = `${config.appOrigin}/setup#token=${token}`;
  const payload: DeliveryPayload = { setupUrl, from: sender, subject: "Set up your TradeCortex account",
    text: `Your place is approved. Use this private link to set up your TradeCortex account:\n\n${setupUrl}\n\nIf you already have a TradeCortex account, sign in with that account to accept the invitation.` };
  const nonce = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", key, nonce);
  cipher.setAAD(context(ref, digest));
  const content = Buffer.concat([cipher.update(JSON.stringify(payload), "utf8"), cipher.final()]);
  const ciphertext = Buffer.concat([nonce, cipher.getAuthTag(), content]).toString("hex");
  return { digest, ciphertext, keyRef: ref, validity };
}

export function decryptInvitation(ciphertextHex: string, keyRef: string, tokenDigestHex: string): DeliveryPayload | null {
  const key = encryptionKey(keyRef);
  if (!key || !digestPattern.test(tokenDigestHex) || !/^(?:[a-f0-9]{2}){29,2048}$/.test(ciphertextHex)) return null;

  try {
    const sealed = Buffer.from(ciphertextHex, "hex");
    const decipher = createDecipheriv("aes-256-gcm", key, sealed.subarray(0, 12));
    decipher.setAAD(context(keyRef, tokenDigestHex));
    decipher.setAuthTag(sealed.subarray(12, 28));
    const plain = Buffer.concat([decipher.update(sealed.subarray(28)), decipher.final()]).toString("utf8");
    const payload: unknown = JSON.parse(plain);
    if (!payload || typeof payload !== "object" || !("setupUrl" in payload) || !("from" in payload)
      || !("subject" in payload) || !("text" in payload)
      || typeof payload.setupUrl !== "string" || typeof payload.from !== "string" || !payload.from
      || payload.from.length > 320 || /[\r\n]/.test(payload.from)
      || typeof payload.subject !== "string" || !payload.subject || payload.subject.length > 120 || /[\r\n]/.test(payload.subject)
      || typeof payload.text !== "string" || payload.text.length > 1300 || !payload.text.includes(payload.setupUrl)) return null;
    const url = new URL(payload.setupUrl);
    const token = url.hash.slice(7);
    const local = url.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
    if ((url.protocol !== "https:" && !local) || url.pathname !== "/setup" || url.search || url.username || url.password || !url.hash.startsWith("#token=")
      || !tokenPattern.test(token) || tokenDigest(token) !== tokenDigestHex) return null;
    return { setupUrl: payload.setupUrl, from: payload.from, subject: payload.subject, text: payload.text };
  } catch {
    return null;
  }
}
