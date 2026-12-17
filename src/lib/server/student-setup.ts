import "server-only";

import { z } from "zod";
import { apiHandler, readJson } from "./api";
import { authForMutation } from "./auth";
import {
  accountPassword, accountRequest, accountService, checkAccountRate, clearScopedCookie,
  currentSetupDigest, setScopedCookie, setupCookie, signedSetupProof, tokenDigest, tokenProof, type AccountFlowConfig,
} from "./account-flow";

const setupInput = z.strictObject({ token: tokenProof });
const acceptInput = z.discriminatedUnion("mode", [
  z.strictObject({ mode: z.literal("create_account"), password: accountPassword }),
  z.strictObject({ mode: z.literal("use_current_account") }),
]);
const claimed = z.object({ kind: z.literal("claimed"), claimId: z.uuid(), recipientEmail: z.email() });
const activated = z.object({ kind: z.literal("activated"), enrolmentId: z.uuid(), cohortCode: z.string().regex(/^[A-Z0-9][A-Z0-9-]{1,23}$/) });

async function verifiedExistingAccount(config: AccountFlowConfig) {
  const session = await authForMutation(config.auth);
  const { data: { user }, error } = await session.client.auth.getUser();
  if (error?.status === 429) return { problem: "RATE_LIMITED" } as const;
  if (error && error.name !== "AuthSessionMissingError" && (!error.status || error.status >= 500)) {
    return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  }
  if (error || !user?.email_confirmed_at || !user.email || user.is_anonymous) return { problem: "SIGN_IN_REQUIRED" } as const;
  const { data, error: claimsError } = await session.client.auth.getClaims();
  if (claimsError?.status === 429) return { problem: "RATE_LIMITED" } as const;
  if (claimsError && (!claimsError.status || claimsError.status >= 500)) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (claimsError || data?.claims.sub !== user.id) return { problem: "SIGN_IN_REQUIRED" } as const;

  const now = Math.floor(Date.now() / 1000);
  const recentPassword = Array.isArray(data.claims.amr) && data.claims.amr.some((entry) => entry
    && typeof entry === "object" && entry.method === "password" && Number.isInteger(entry.timestamp)
    && entry.timestamp <= now && entry.timestamp >= now - 10 * 60);
  if (!recentPassword) return { problem: "SIGN_IN_TO_CONTINUE" } as const;
  return { identity: user.id, email: user.email.trim().toLowerCase(), commitCookies: session.commitCookies } as const;
}

export const prepareStudentSetup = apiHandler(async (response, request: Request) => {
  const guard = accountRequest(request);
  if (guard.problem) return response.problem(guard.problem);
  const input = await readJson(request, setupInput);
  if (input.problem) return response.problem(input.problem);

  const digest = tokenDigest(input.data.token);
  const rate = await checkAccountRate(guard.config, request, "setup_prepare", digest);
  if (rate.problem) return response.problem(rate.problem, { retryAfter: rate.retryAfter });
  const { data, error } = await accountService(guard.config).rpc("prepare_tc_student_setup", { p_digest: digest });
  if (error) return response.problem("TEMPORARILY_UNAVAILABLE");
  const expires = typeof data === "string" ? new Date(data) : null;
  if (!expires || !Number.isFinite(expires.getTime()) || expires.getTime() <= Date.now()) {
    await clearScopedCookie(setupCookie);
    return response.problem("CAPABILITY_UNAVAILABLE");
  }
  await setScopedCookie(setupCookie, signedSetupProof(guard.config, digest, expires), expires);
  return response.json({ expiresAt: expires.toISOString() });
});

export const acceptStudentSetup = apiHandler(async (response, request: Request) => {
  const guard = accountRequest(request);
  if (guard.problem) return response.problem(guard.problem);
  const digest = await currentSetupDigest(guard.config);
  if (!digest) return response.problem("CAPABILITY_UNAVAILABLE");
  const input = await readJson(request, acceptInput);
  if (input.problem) return response.problem(input.problem);
  const rate = await checkAccountRate(guard.config, request, "setup_accept", digest);
  if (rate.problem) return response.problem(rate.problem, { retryAfter: rate.retryAfter });

  const existing = input.data.mode === "use_current_account" ? await verifiedExistingAccount(guard.config) : null;
  if (existing?.problem) return response.problem(existing.problem);
  const service = accountService(guard.config);
  const { data: claimData, error: claimError } = await service.rpc("claim_tc_student_setup", { p_digest: digest });
  if (claimError) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (claimData?.kind === "busy") return response.problem("SETUP_IN_PROGRESS");
  if (claimData?.kind === "unavailable") {
    await clearScopedCookie(setupCookie);
    return response.problem("CAPABILITY_UNAVAILABLE");
  }
  const claim = claimed.safeParse(claimData);
  if (!claim.success) return response.problem("TEMPORARILY_UNAVAILABLE");
  const { claimId, recipientEmail } = claim.data;
  const setupScope = { p_digest: digest, p_claim: claimId };
  let committed = false;
  try {
    let identity = existing?.identity;
    if (input.data.mode === "create_account") {
      const { data, error } = await service.auth.admin.createUser({
        email: recipientEmail, password: input.data.password, email_confirm: true,
      });
      if (error?.code === "email_exists" || error?.code === "user_already_exists") return response.problem("SIGN_IN_TO_CONTINUE");
      if (error?.status === 429) return response.problem("RATE_LIMITED");
      if (error?.code === "weak_password" || error?.code === "validation_failed") return response.problem("VALIDATION_FAILED");
      if (error || !data.user) return response.problem("TEMPORARILY_UNAVAILABLE");
      identity = data.user.id;
    } else if (existing?.email !== recipientEmail) {
      return response.problem("ACCESS_DENIED");
    }
    if (!identity) return response.problem("TEMPORARILY_UNAVAILABLE");

    const { data, error } = await service.rpc("activate_tc_student_setup", { ...setupScope, p_identity: identity });
    if (error) return response.problem("TEMPORARILY_UNAVAILABLE");
    if (data?.kind === "identity_mismatch") return response.problem("ACCESS_DENIED");
    if (data?.kind === "unavailable") return response.problem("CAPABILITY_UNAVAILABLE");
    const activation = activated.safeParse(data);
    if (!activation.success) return response.problem("TEMPORARILY_UNAVAILABLE");

    committed = true;
    existing?.commitCookies();
    await clearScopedCookie(setupCookie);
    return response.json({
      enrolmentId: activation.data.enrolmentId, cohortCode: activation.data.cohortCode,
      state: "active", signInRequired: input.data.mode === "create_account",
    });
  } finally {
    if (!committed) await service.rpc("release_tc_student_setup", setupScope);
  }
});
