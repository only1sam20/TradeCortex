import "server-only";

import { createHmac, timingSafeEqual } from "node:crypto";
import { cookies } from "next/headers";
import { z } from "zod";
import { accountFlowConfig, flowKey, scopedToken, tokenDigest, type AccountFlowConfig } from "./account-flow";

const reviewCookie = "__Secure-tc-review";
const cookiePath = "/api/v1/review-submission";
const sessionDuration = 30 * 60 * 1000;

export const reviewToken = z.string().length(43).regex(/^[A-Za-z0-9_-]+$/);
export const noticeVersion = z.string().min(1).refine((value) => value.isWellFormed()
  && [...value].length <= 80 && value === value.trim() && !/\p{Cc}/u.test(value));

const consentNotice = z.strictObject({
  version: noticeVersion,
  notice: z.string().trim().min(1).max(12000).refine((value) => value.isWellFormed() && !value.includes("\0")),
});

const proofSchema = z.tuple([
  z.string().length(64).regex(/^[a-f0-9]+$/), noticeVersion, z.number().int().positive(),
]);

export function reviewConsentNotice() {
  const parsed = consentNotice.safeParse({
    version: process.env.TC_REVIEW_CONSENT_VERSION,
    notice: process.env.TC_REVIEW_CONSENT_NOTICE,
  });
  return parsed.success ? parsed.data : null;
}

export function createReviewInvite() {
  const config = accountFlowConfig();
  const configuredDuration = process.env.TC_REVIEW_INVITE_VALID_SECONDS ?? "";
  const validSeconds = /^[0-9]{3,6}$/.test(configuredDuration) ? Number(configuredDuration) : 0;
  if (!config || !config.auth.secureCookies || !reviewConsentNotice() || validSeconds < 900 || validSeconds > 604800) return null;

  const token = scopedToken();
  return {
    tokenDigest: tokenDigest(token), validSeconds,
    shareUrl: `${config.auth.appOrigin}/review/submit#token=${token}`,
  };
}

function reviewSignature(config: AccountFlowConfig, payload: string) {
  return createHmac("sha256", flowKey(config, "review-cookie-v1"))
    .update(JSON.stringify([config.auth.appOrigin, payload])).digest();
}

export function reviewSessionExpiry(invitationExpiry: string) {
  return new Date(Math.min(Date.parse(invitationExpiry), Date.now() + sessionDuration));
}

export async function readReviewProof(config: AccountFlowConfig) {
  const cookie = (await cookies()).get(reviewCookie)?.value;
  const match = cookie?.match(/^([A-Za-z0-9_-]{20,1100})\.([A-Za-z0-9_-]{43})$/);
  if (!match) return null;
  const [, payload, encodedSignature] = match;
  const signature = Buffer.from(encodedSignature, "base64url");
  if (signature.toString("base64url") !== encodedSignature || !timingSafeEqual(signature, reviewSignature(config, payload))) return null;

  try {
    const result = proofSchema.safeParse(JSON.parse(Buffer.from(payload, "base64url").toString("utf8")));
    if (!result.success || result.data[2] <= Date.now()) return null;
    const [digest, version, expiry] = result.data;
    return { digest, version, expires: new Date(expiry) };
  } catch {
    return null;
  }
}

async function setReviewCookie(value: string, expires: Date) {
  (await cookies()).set(reviewCookie, value, { path: cookiePath, httpOnly: true, secure: true, sameSite: "lax", expires });
}

export async function writeReviewProof(config: AccountFlowConfig, digest: string, version: string, expires: Date) {
  const payload = Buffer.from(JSON.stringify([digest, version, expires.getTime()])).toString("base64url");
  await setReviewCookie(`${payload}.${reviewSignature(config, payload).toString("base64url")}`, expires);
}

export async function clearReviewProof() {
  await setReviewCookie("", new Date(0));
}
