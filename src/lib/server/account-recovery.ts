import "server-only";

import { createCipheriv, createDecipheriv, randomBytes } from "node:crypto";
import { z } from "zod";
import { apiHandler, readJson } from "./api";
import {
  accountPassword, accountRequest, accountService, checkAccountRate, clearScopedCookie,
  currentRecoveryToken, emailAddress, flowKey, recoveryCookie, scopedToken, setScopedCookie,
  standaloneAuth, tokenDigest, tokenProof, type AccountFlowConfig,
} from "./account-flow";

const recoveryRequest = z.strictObject({ email: emailAddress });
const recoveryProof = z.strictObject({ tokenHash: tokenProof });
const recoveryPassword = z.strictObject({ password: accountPassword });
const providerSession = z.strictObject({ access_token: z.string().min(1), refresh_token: z.string().min(1) });
const recoveryClaim = z.strictObject({ identity: z.uuid(), claimId: z.uuid(), ciphertext: z.string().regex(/^\\x[a-f0-9]+$/) });
const recoveryKeyPurpose = "recovery-provider-session-v1";

function encryptedSession(config: AccountFlowConfig, digest: string, identity: string, session: z.infer<typeof providerSession>) {
  const nonce = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", flowKey(config, recoveryKeyPurpose), nonce);
  cipher.setAAD(Buffer.from(`${digest}:${identity}`));
  const encrypted = Buffer.concat([cipher.update(JSON.stringify(session), "utf8"), cipher.final()]);
  return `\\x${Buffer.concat([nonce, cipher.getAuthTag(), encrypted]).toString("hex")}`;
}

function providerProof(config: AccountFlowConfig, digest: string, identity: string, ciphertext: string) {
  const bytes = Buffer.from(ciphertext.slice(2), "hex");
  if (bytes.length < 29 || bytes.length > 16_384) return null;
  try {
    const cipher = createDecipheriv("aes-256-gcm", flowKey(config, recoveryKeyPurpose), bytes.subarray(0, 12));
    cipher.setAAD(Buffer.from(`${digest}:${identity}`));
    cipher.setAuthTag(bytes.subarray(12, 28));
    const plaintext = Buffer.concat([cipher.update(bytes.subarray(28)), cipher.final()]);
    const parsed = providerSession.safeParse(JSON.parse(plaintext.toString("utf8")));
    return parsed.success ? parsed.data : null;
  } catch {
    return null;
  }
}

export const requestRecovery = apiHandler(async (response, request: Request) => {
  const guard = accountRequest(request);
  if (guard.problem) return response.problem(guard.problem);
  const input = await readJson(request, recoveryRequest);
  if (input.problem) return response.problem(input.problem);
  const { email } = input.data;
  const rate = await checkAccountRate(guard.config, request, "recovery_request", email);
  if (rate.problem) return response.problem(rate.problem, { retryAfter: rate.retryAfter });

  if (guard.config.environment === "preview") {
    const testAddress = emailAddress.safeParse(process.env.TC_RECOVERY_TEST_EMAIL);
    if (!testAddress.success) return response.problem("TEMPORARILY_UNAVAILABLE");
    if (testAddress.data !== email) return response.json({ status: "accepted" }, 202);
  }

  // A provider outcome can depend on whether the account exists. Keep the public receipt generic.
  try {
    await standaloneAuth(guard.config).resetPasswordForEmail(email, { redirectTo: `${guard.config.auth.appOrigin}/recover/reset` });
  } catch {
    // The public receipt acknowledges the request independently of delivery.
  }
  return response.json({ status: "accepted" }, 202);
});

export const verifyRecovery = apiHandler(async (response, request: Request) => {
  const guard = accountRequest(request);
  if (guard.problem) return response.problem(guard.problem);
  const input = await readJson(request, recoveryProof);
  if (input.problem) return response.problem(input.problem);
  const rate = await checkAccountRate(guard.config, request, "recovery_verify", tokenDigest(input.data.tokenHash));
  if (rate.problem) return response.problem(rate.problem, { retryAfter: rate.retryAfter });

  const auth = standaloneAuth(guard.config);
  const { data, error } = await auth.verifyOtp({ type: "recovery", token_hash: input.data.tokenHash });
  if (error?.status === 429) return response.problem("RATE_LIMITED");
  if (error && (!error.status || error.status >= 500)) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (error || !data.session) return response.problem("CAPABILITY_UNAVAILABLE");

  let persisted = false;
  try {
    if (!data.user?.email_confirmed_at || data.user.is_anonymous || !data.session.expires_at) {
      return response.problem("CAPABILITY_UNAVAILABLE");
    }
    const expires = new Date(Math.min(Date.now() + 590_000, data.session.expires_at * 1_000));
    if (expires.getTime() <= Date.now()) return response.problem("CAPABILITY_UNAVAILABLE");

    const token = scopedToken();
    const digest = tokenDigest(token);
    const ciphertext = encryptedSession(guard.config, digest, data.user.id, {
      access_token: data.session.access_token, refresh_token: data.session.refresh_token,
    });
    const stored = await accountService(guard.config).rpc("issue_tc_account_recovery", {
      p_digest: digest, p_identity: data.user.id, p_ciphertext: ciphertext, p_expires: expires.toISOString(),
    });
    if (stored.error || stored.data !== true) return response.problem("TEMPORARILY_UNAVAILABLE");

    await setScopedCookie(recoveryCookie, token, expires);
    persisted = true;
    return response.json({ expiresAt: expires.toISOString() });
  } finally {
    if (!persisted) await auth.signOut({ scope: "local" });
  }
});

export const completeRecovery = apiHandler(async (response, request: Request) => {
  const guard = accountRequest(request);
  if (guard.problem) return response.problem(guard.problem);
  const token = await currentRecoveryToken();
  if (!token) return response.problem("CAPABILITY_UNAVAILABLE");
  const input = await readJson(request, recoveryPassword);
  if (input.problem) return response.problem(input.problem);
  const digest = tokenDigest(token);
  const rate = await checkAccountRate(guard.config, request, "recovery_complete", digest);
  if (rate.problem) return response.problem(rate.problem, { retryAfter: rate.retryAfter });

  const service = accountService(guard.config);
  const { data, error } = await service.rpc("claim_tc_account_recovery", { p_digest: digest });
  if (error) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (data === null) return response.problem("CAPABILITY_UNAVAILABLE");
  const claim = recoveryClaim.safeParse(data);
  if (!claim.success) return response.problem("TEMPORARILY_UNAVAILABLE");
  const { identity, claimId, ciphertext } = claim.data;
  const proof = providerProof(guard.config, digest, identity, ciphertext);
  let consume = false;
  let finishFailed = false;
  let result: Response;
  try {
    if (!proof) {
      consume = true;
      return response.problem("CAPABILITY_UNAVAILABLE");
    }
    const auth = standaloneAuth(guard.config);
    const restored = await auth.setSession(proof);
    if (restored.error?.status === 429) return response.problem("RATE_LIMITED");
    if (restored.error && (!restored.error.status || restored.error.status >= 500)) return response.problem("TEMPORARILY_UNAVAILABLE");
    if (restored.error || restored.data.user?.id !== identity || !restored.data.user.email_confirmed_at) {
      consume = true;
      return response.problem("CAPABILITY_UNAVAILABLE");
    }

    const changed = await auth.updateUser({ password: input.data.password });
    if (changed.error?.status === 429) return response.problem("RATE_LIMITED");
    if (changed.error && (!changed.error.status || changed.error.status >= 500)) return response.problem("TEMPORARILY_UNAVAILABLE");
    if (["weak_password", "same_password", "validation_failed"].includes(changed.error?.code ?? "")) {
      return response.problem("VALIDATION_FAILED");
    }
    if (changed.error || changed.data.user?.id !== identity) {
      consume = true;
      return response.problem("CAPABILITY_UNAVAILABLE");
    }

    consume = true;
    const ended = await auth.signOut({ scope: "global" });
    result = ended.error ? response.problem("TEMPORARILY_UNAVAILABLE") : response.empty();
  } finally {
    const finished = await service.rpc("finish_tc_account_recovery", { p_digest: digest, p_claim: claimId, p_consume: consume });
    if (consume) await clearScopedCookie(recoveryCookie);
    finishFailed = consume && (Boolean(finished.error) || finished.data !== true);
  }
  return finishFailed ? response.problem("TEMPORARILY_UNAVAILABLE") : result;
});
