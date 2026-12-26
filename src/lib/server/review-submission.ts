import "server-only";

import { after } from "next/server";
import { z } from "zod";
import { apiHandler, isSameOrigin, readJson, type ProblemCode } from "./api";
import { accountFlowConfig, accountService, checkAccountRate, tokenDigest, type AccountFlowConfig } from "./account-flow";
import { screenedReviewPolicy } from "./review-auto-approval";
import { reviewEvidenceLimits } from "./review-evidence-config";
import {
  clearReviewProof, noticeVersion, readReviewProof, reviewConsentNotice, reviewSessionExpiry, reviewToken, writeReviewProof,
} from "./review-invite";

const storedText = (max: number) => z.string().trim().min(1).refine((value) => value.isWellFormed()
  && [...value].length <= max && !value.includes("\0"));
const prepareInput = z.strictObject({ token: reviewToken });
const submissionInput = z.strictObject({
  displayName: storedText(100),
  feedback: storedText(6000),
  evidenceIds: z.array(z.uuid()).refine((ids) => new Set(ids.map((id) => id.toLowerCase())).size === ids.length),
  consent: z.strictObject({ granted: z.boolean(), noticeVersion }),
});

export const currentEvidence = z.strictObject({
  id: z.uuid(), state: z.enum(["reserved", "ready", "rejected", "purge_due"]), reservationExpiresAt: z.iso.datetime(),
});
const availableForm = z.strictObject({ outcome: z.literal("ok"), expiresAt: z.iso.datetime(), evidence: z.array(currentEvidence).default([]) });
const submitted = z.strictObject({ outcome: z.literal("submitted"), submittedAt: z.iso.datetime() });
const submitProblems = {
  invalid: "VALIDATION_FAILED",
  unavailable: "CAPABILITY_UNAVAILABLE",
  consent_notice_changed: "CONSENT_NOTICE_CHANGED",
  evidence_not_ready: "EVIDENCE_NOT_READY",
} as const satisfies Record<string, ProblemCode>;

export function reviewConfig() {
  const flow = accountFlowConfig();
  const consent = reviewConsentNotice();
  return flow?.auth.secureCookies && consent ? { flow, consent } : null;
}

function formDocument(version: string, expires: Date, evidence: z.infer<typeof currentEvidence>[]) {
  const limits = reviewEvidenceLimits();
  return {
    consentNoticeVersion: version,
    expiresAt: expires.toISOString(),
    evidenceLimits: { mediaTypes: limits?.mediaTypes ?? [], maxBytes: limits?.maxBytes ?? 1, maxCount: limits?.maxCount ?? 1 },
    evidence,
  };
}

async function readAvailableForm(config: AccountFlowConfig, digest: string) {
  const { data, error, status } = await accountService(config).rpc("read_tc_review_form", { p_token_digest: digest });
  if (status === 429) return { problem: "RATE_LIMITED" } as const;
  if (error) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (data?.outcome === "unavailable") return { problem: "CAPABILITY_UNAVAILABLE" } as const;
  const parsed = availableForm.safeParse(data);
  if (!parsed.success) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  return { expiresAt: parsed.data.expiresAt, evidence: parsed.data.evidence } as const;
}

export const prepareReview = apiHandler(async (response, request: Request) => {
  const config = reviewConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.flow.auth.appOrigin)) return response.problem("ACCESS_DENIED");
  const input = await readJson(request, prepareInput);
  if (input.problem) return response.problem(input.problem);

  const digest = tokenDigest(input.data.token);
  const rate = await checkAccountRate(config.flow, request, "review_prepare", digest);
  if (rate.problem) return response.problem(rate.problem, { retryAfter: rate.retryAfter });
  const live = await readAvailableForm(config.flow, digest);
  if (live.problem) {
    if (live.problem === "CAPABILITY_UNAVAILABLE") await clearReviewProof();
    return response.problem(live.problem);
  }
  const expires = reviewSessionExpiry(live.expiresAt);
  if (expires.getTime() <= Date.now()) {
    await clearReviewProof();
    return response.problem("CAPABILITY_UNAVAILABLE");
  }
  await writeReviewProof(config.flow, digest, config.consent.version, expires);
  return response.json(formDocument(config.consent.version, expires, live.evidence));
});

export const readReview = apiHandler(async (response) => {
  const config = reviewConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  const proof = await readReviewProof(config.flow);
  if (!proof) return response.problem("CAPABILITY_UNAVAILABLE");

  const live = await readAvailableForm(config.flow, proof.digest);
  if (live.problem) {
    if (live.problem === "CAPABILITY_UNAVAILABLE") await clearReviewProof();
    return response.problem(live.problem);
  }
  const expires = new Date(Math.min(proof.expires.getTime(), Date.parse(live.expiresAt)));
  if (expires.getTime() <= Date.now()) {
    await clearReviewProof();
    return response.problem("CAPABILITY_UNAVAILABLE");
  }
  if (proof.version !== config.consent.version || expires.getTime() !== proof.expires.getTime()) {
    await writeReviewProof(config.flow, proof.digest, config.consent.version, expires);
  }
  return response.json(formDocument(config.consent.version, expires, live.evidence));
});

export const submitReview = apiHandler(async (response, request: Request) => {
  const config = reviewConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.flow.auth.appOrigin)) return response.problem("ACCESS_DENIED");
  const proof = await readReviewProof(config.flow);
  if (!proof) return response.problem("CAPABILITY_UNAVAILABLE");
  const input = await readJson(request, submissionInput, 100000);
  if (input.problem) return response.problem(input.problem);

  const { displayName, feedback, consent, evidenceIds } = input.data;
  if (proof.version !== config.consent.version || consent.noticeVersion !== proof.version) {
    return response.problem("CONSENT_NOTICE_CHANGED");
  }
  const limits = reviewEvidenceLimits();
  if (evidenceIds.length > (limits?.maxCount ?? 0)) return response.problem("EVIDENCE_NOT_READY");
  const rate = await checkAccountRate(config.flow, request, "review_submit", proof.digest);
  if (rate.problem) return response.problem(rate.problem, { retryAfter: rate.retryAfter });

  const service = accountService(config.flow);
  const { data, error, status } = await service.rpc("submit_tc_review", {
    p_token_digest: proof.digest, p_display_name: displayName, p_feedback: feedback,
    p_granted: consent.granted, p_notice_version: consent.noticeVersion, p_current_notice_version: config.consent.version,
    p_evidence_ids: evidenceIds,
  });
  if (status === 429) return response.problem("RATE_LIMITED");
  if (error) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (typeof data?.outcome === "string" && Object.hasOwn(submitProblems, data.outcome)) {
    const problem = submitProblems[data.outcome as keyof typeof submitProblems];
    if (problem === "CAPABILITY_UNAVAILABLE") await clearReviewProof();
    return response.problem(problem);
  }
  const result = submitted.safeParse(data);
  if (!result.success) return response.problem("TEMPORARILY_UNAVAILABLE");
  const { submittedAt } = result.data;
  await clearReviewProof();

  const policy = consent.granted && evidenceIds.length === 0
    ? screenedReviewPolicy(config.flow.environment, displayName, feedback) : null;
  if (policy) {
    after(async () => {
      const publication = await service.rpc("auto_publish_tc_text_review", {
        p_token_digest: proof.digest, p_submitted_at: submittedAt,
        p_notice_version: config.consent.version, p_policy_version: policy,
      }).abortSignal(AbortSignal.timeout(5000));
      if (publication.error) console.warn("Automatic review publication was deferred.");
    });
  }
  return response.json({ status: "pending", submittedAt });
});
