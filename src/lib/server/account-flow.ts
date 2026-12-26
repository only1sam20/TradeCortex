import "server-only";

import { createHash, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { isIP } from "node:net";
import { createClient } from "@supabase/supabase-js";
import { cookies } from "next/headers";
import { z } from "zod";
import { validStudentPassword } from "@/lib/student-password";
import { isSameOrigin } from "./api";
import { authConfig } from "./config";

export const setupCookie = "__Secure-tc-setup";
export const recoveryCookie = "__Secure-tc-recovery";
export const tokenProof = z.string().min(20).max(512);
export const accountPassword = z.string().refine(validStudentPassword);
export const emailAddress = z.string().trim().toLowerCase().pipe(z.email().max(254));
const setupProof = z.tuple([z.string().regex(/^[a-f0-9]{64}$/), z.number().int()]);

type RatePurpose = "setup_prepare" | "setup_accept" | "review_prepare" | "review_submit" | "review_evidence"
  | "recovery_request" | "recovery_verify" | "recovery_complete";

const authOptions = { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false };

export function accountFlowConfig() {
  const auth = authConfig();
  const secret = process.env.SUPABASE_SECRET_KEY?.trim();
  const workflowKey = process.env.TC_WORKFLOW_SECRET;
  if (!auth || !secret?.startsWith("sb_secret_") || !workflowKey || !/^[a-f0-9]{64}$/i.test(workflowKey)) return null;
  return { auth, secret, workflowKey: Buffer.from(workflowKey, "hex"), environment: process.env.TC_ENV ?? "local" };
}

export function accountRequest(request: Request) {
  const config = accountFlowConfig();
  if (!config) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (!isSameOrigin(request, config.auth.appOrigin)) return { problem: "ACCESS_DENIED" } as const;
  return { config } as const;
}

export type AccountFlowConfig = NonNullable<ReturnType<typeof accountFlowConfig>>;

export function accountService(config: AccountFlowConfig) {
  return createClient(config.auth.url, config.secret, { auth: authOptions });
}

export function standaloneAuth(config: AccountFlowConfig) {
  return createClient(config.auth.url, config.auth.key, { auth: authOptions }).auth;
}

export function tokenDigest(value: string) {
  return createHash("sha256").update(value).digest("hex");
}

export function scopedToken() {
  return randomBytes(32).toString("base64url");
}

export function flowKey(config: AccountFlowConfig, purpose: string) {
  return createHmac("sha256", config.workflowKey).update(purpose).digest();
}

function setupSignature(config: AccountFlowConfig, encoded: string) {
  return createHmac("sha256", flowKey(config, "student-setup-cookie-v1")).update(encoded).digest();
}

export function signedSetupProof(config: AccountFlowConfig, digest: string, expires: Date) {
  const encoded = Buffer.from(JSON.stringify([digest, expires.getTime()])).toString("base64url");
  return `${encoded}.${setupSignature(config, encoded).toString("base64url")}`;
}

export async function currentSetupDigest(config: AccountFlowConfig) {
  const proof = (await cookies()).get(setupCookie)?.value;
  const match = proof?.match(/^([A-Za-z0-9_-]{20,200})\.([A-Za-z0-9_-]{43})$/);
  if (!match) return null;
  const [, encoded, encodedSignature] = match;
  const signature = Buffer.from(encodedSignature, "base64url");
  if (!timingSafeEqual(signature, setupSignature(config, encoded))) return null;
  try {
    const parsed = setupProof.safeParse(JSON.parse(Buffer.from(encoded, "base64url").toString("utf8")));
    return parsed.success && parsed.data[1] > Date.now() ? parsed.data[0] : null;
  } catch {
    return null;
  }
}

export async function currentRecoveryToken() {
  const value = (await cookies()).get(recoveryCookie)?.value;
  return value && /^[A-Za-z0-9_-]{43}$/.test(value) ? value : null;
}

export async function setScopedCookie(name: string, value: string, expires: Date) {
  (await cookies()).set(name, value, { path: "/", httpOnly: true, secure: true, sameSite: "lax", expires });
}

export async function clearScopedCookie(name: string) {
  await setScopedCookie(name, "", new Date(0));
}

export async function checkAccountRate(config: AccountFlowConfig, request: Request, purpose: RatePurpose, subject: string) {
  const address = config.environment === "local" ? "127.0.0.1"
    : process.env.VERCEL === "1" ? request.headers.get("x-vercel-forwarded-for") : null;
  if (!address || !isIP(address)) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const key = flowKey(config, "account-rate-v1");
  const digest = (kind: string, value: string) => createHmac("sha256", key)
    .update(JSON.stringify([purpose, kind, value])).digest("hex");
  const { data, error } = await accountService(config).rpc("take_tc_account_attempt", {
    p_purpose: purpose, p_network: digest("network", address), p_subject: digest("subject", subject),
  });
  if (error || typeof data !== "number" || !Number.isInteger(data) || data < 0) {
    return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  }
  return data > 0 ? { problem: "RATE_LIMITED", retryAfter: data } as const : {};
}
