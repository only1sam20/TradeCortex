import "server-only";

import { z } from "zod";
import { apiHandler, isSameOrigin, readJson, type ProblemCode } from "./api";
import { authForMutation, currentAccess, founderFactorLabel } from "./auth";
import { authConfig } from "./config";

const challengeInput = z.strictObject({ factorId: z.uuid() });
const verificationInput = challengeInput.extend({ challengeId: z.uuid(), code: z.string().regex(/^\d{6}$/) });
const factorId = z.uuid();
const provisioningUri = z.string().max(1000).startsWith("otpauth://totp/");

async function founderMfa(request: Request) {
  const config = authConfig();
  if (!config) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (!isSameOrigin(request, config.appOrigin)) return { problem: "ACCESS_DENIED" } as const;

  const auth = await authForMutation(config);
  const access = await currentAccess(auth.client);
  if (access.kind === "visitor") return { problem: "SIGN_IN_REQUIRED" } as const;
  if (access.kind === "rate-limited") return { problem: "RATE_LIMITED" } as const;
  if (access.kind !== "account") return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (access.session.actor !== "founder_admin") return { problem: "ACCESS_DENIED" } as const;

  auth.commitCookies();
  return { auth, access } as const;
}

function ownsAvailableFactor(access: NonNullable<Awaited<ReturnType<typeof founderMfa>>["access"]>, id: string) {
  return access.totpFactors.some((factor) => factor.id === id
    && (factor.status === "verified" || (factor.status === "unverified" && !access.hasVerifiedFactor)));
}

function providerProblem(status: number | undefined, fallback: ProblemCode): ProblemCode {
  if (status === 429) return "RATE_LIMITED";
  if (status === 401) return "SIGN_IN_REQUIRED";
  if (status === 403) return "ACCESS_DENIED";
  if (!status || status >= 500) return "TEMPORARILY_UNAVAILABLE";
  return fallback;
}

export const enrolFounderFactor = apiHandler(async (response, request: Request) => {
  const actor = await founderMfa(request);
  if (actor.problem) return response.problem(actor.problem);
  if (!actor.access.hasRecentPassword) return response.problem("ACCESS_DENIED");
  if (actor.access.hasVerifiedFactor) return response.problem("FACTOR_ENROLMENT_UNAVAILABLE");

  const { data, error } = await actor.auth.client.auth.mfa.enroll({
    factorType: "totp", friendlyName: founderFactorLabel, issuer: "TradeCortex",
  });
  if (error) {
    if (error.code === "mfa_totp_enroll_not_enabled") return response.problem("TEMPORARILY_UNAVAILABLE");
    return response.problem(providerProblem(error.status, "FACTOR_ENROLMENT_UNAVAILABLE"));
  }
  if (!factorId.safeParse(data.id).success || !provisioningUri.safeParse(data.totp.uri).success) {
    return response.problem("INTERNAL_ERROR");
  }
  return response.json({ factorId: data.id, totpUri: data.totp.uri }, 201);
});

export const challengeFounderFactor = apiHandler(async (response, request: Request) => {
  const actor = await founderMfa(request);
  if (actor.problem) return response.problem(actor.problem);
  const input = await readJson(request, challengeInput);
  if (input.problem) return response.problem(input.problem);
  if (!ownsAvailableFactor(actor.access, input.data.factorId)) return response.problem("RESOURCE_UNAVAILABLE");

  const { data, error } = await actor.auth.client.auth.mfa.challenge(input.data);
  if (error) return response.problem(providerProblem(error.status, "RESOURCE_UNAVAILABLE"));
  if (data.type !== "totp" || !factorId.safeParse(data.id).success || !Number.isFinite(data.expires_at)) {
    return response.problem("INTERNAL_ERROR");
  }
  return response.json({ challengeId: data.id, expiresAt: new Date(data.expires_at * 1000).toISOString() }, 201);
});

export const verifyFounderFactor = apiHandler(async (response, request: Request) => {
  const actor = await founderMfa(request);
  if (actor.problem) return response.problem(actor.problem);
  const input = await readJson(request, verificationInput);
  if (input.problem) return response.problem(input.problem);
  if (!ownsAvailableFactor(actor.access, input.data.factorId)) return response.problem("FACTOR_CHALLENGE_UNAVAILABLE");

  const { error } = await actor.auth.client.auth.mfa.verify(input.data);
  if (error) {
    if (error.code === "mfa_totp_verify_not_enabled") return response.problem("TEMPORARILY_UNAVAILABLE");
    return response.problem(providerProblem(error.status, "FACTOR_CHALLENGE_UNAVAILABLE"));
  }

  const access = await currentAccess(actor.auth.client);
  if (access.kind === "rate-limited") return response.problem("RATE_LIMITED");
  if (access.kind !== "account") return response.problem("TEMPORARILY_UNAVAILABLE");
  if (access.userId !== actor.access.userId || access.session.actor !== "founder_admin"
    || access.session.assuranceLevel !== "aal2" || !access.session.verifiedFactors.some(({ id }) => id === input.data.factorId)) {
    return response.problem("ACCESS_DENIED");
  }
  actor.auth.commitCookies();
  return response.json(access.session);
});
