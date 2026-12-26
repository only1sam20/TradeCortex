import "server-only";

import { z } from "zod";
import type { ProblemCode } from "./api";
import { inboxActor } from "./enquiries";
import { parsePublicListQuery, type PublicListQuery } from "./public-pagination";
import { createReviewInvite } from "./review-invite";
import { deliverReviewDerivative, evidenceClient, parseEvidenceSource } from "./public-review-evidence";
import { readAdminCursor, workflowKey, writeAdminCursor } from "./workflow-cursor";

export { inboxActor as founderReviewAccess };
type Founder = NonNullable<Awaited<ReturnType<typeof inboxActor>>["access"]>;
type Result<Data> = { data: Data; problem?: never } | { problem: ProblemCode; data?: never };

export const adminReviewId = z.uuid();
const timestamp = z.iso.datetime();
const version = z.string().regex(/^[A-Za-z0-9_-]{1,94}(?![\s\S])/);
const reviewState = z.enum(["invited", "pending", "returned", "published", "withdrawn"]);
export const reviewEligibility = z.strictObject({
  relationshipKind: z.enum(["prior_mentorship", "personal_guidance"]),
  mentorshipEntryId: adminReviewId.optional(),
  enrolmentId: adminReviewId.optional(),
});

const normalizedId = adminReviewId.transform((id) => id.toLowerCase());
export const reviewDecision = z.union([
  z.strictObject({
    action: z.literal("publish"), revisionId: normalizedId,
    approvedEvidenceIds: z.array(normalizedId).refine((ids) => new Set(ids).size === ids.length),
  }),
  z.strictObject({
    action: z.enum(["return_for_edits", "withdraw", "record_consent_withdrawal"]), revisionId: normalizedId,
  }),
]);

const evidence = z.strictObject({
  id: adminReviewId,
  previewPath: z.string().min(1).max(512).regex(/^\/(?!\/)[^\\\r\n]*$/),
  approved: z.boolean(),
});
const submission = z.strictObject({
  id: adminReviewId,
  displayName: z.string().min(1).refine((value) => [...value].length <= 100),
  feedback: z.string().min(1).refine((value) => [...value].length <= 6000),
  submittedAt: timestamp,
  consentVersion: z.string().min(1).max(80).nullable(),
  consentedAt: timestamp.nullable(),
  consentRevokedAt: timestamp.nullable(),
  evidence: z.array(evidence),
});
const reviewSchema = z.strictObject({
  id: adminReviewId,
  state: reviewState,
  eligibility: reviewEligibility,
  verifiedAt: timestamp,
  updatedAt: timestamp,
  latestSubmission: submission.nullable(),
  publishedRevisionId: adminReviewId.nullable(),
});
const detailResult = z.strictObject({
  outcome: z.enum(["ok", "created", "reused", "updated"]), review: reviewSchema, version,
});
const listResult = z.strictObject({
  outcome: z.literal("ok"), items: z.array(reviewSchema).max(50),
  nextPosition: z.tuple([timestamp, adminReviewId]).nullable(),
});
const inviteResult = z.strictObject({
  outcome: z.literal("issued"), reviewId: adminReviewId, expiresAt: timestamp, version,
});

export type AdminReview = z.infer<typeof reviewSchema>;
export type ReviewEligibility = z.infer<typeof reviewEligibility>;
export type ReviewDecision = z.infer<typeof reviewDecision>;
export type ReviewQuery = PublicListQuery & { state?: z.infer<typeof reviewState> };

export function reviewEtag(value: string) {
  return `"${value}"`;
}

export function readReviewVersion(tag: string) {
  const value = tag.match(/^"([A-Za-z0-9_-]{1,94})"(?![\s\S])/);
  return value?.[1] ?? null;
}

export function parseReviewQuery(params: URLSearchParams): ReviewQuery | null {
  const values = params.getAll("state");
  if (values.length > 1) return null;
  const state = reviewState.optional().safeParse(values[0]);
  if (!state.success) return null;
  const pagination = new URLSearchParams(params);
  pagination.delete("state");
  const query = parsePublicListQuery(pagination);
  return query && { ...query, state: state.data };
}

function providerProblem(error: { code: string }, status: number): { problem: ProblemCode } {
  if (status === 429) return { problem: "RATE_LIMITED" };
  if (error.code === "42501") return { problem: "ACCESS_DENIED" };
  if (status === 0 || status >= 500 || error.code === "PGRST202") return { problem: "TEMPORARILY_UNAVAILABLE" };
  return { problem: "INTERNAL_ERROR" };
}

function failure(data: unknown): { problem: ProblemCode } {
  const outcome = data && typeof data === "object" && "outcome" in data ? data.outcome : null;
  if (outcome === "missing") return { problem: "RESOURCE_UNAVAILABLE" };
  if (outcome === "stale") return { problem: "STALE_RECORD" };
  if (outcome === "conflict") return { problem: "STATE_CONFLICT" };
  if (outcome === "invalid") return { problem: "VALIDATION_FAILED" };
  if (outcome === "consent_required") return { problem: "CONSENT_REQUIRED" };
  if (outcome === "evidence_not_ready") return { problem: "EVIDENCE_NOT_READY" };
  return { problem: "INTERNAL_ERROR" };
}

type ReviewRecord = { review: AdminReview; version: string; created: boolean };
type RecordMode = "read" | "register" | "moderate";
const expectedOutcomes: Record<RecordMode, readonly string[]> = {
  read: ["ok"], register: ["created", "reused"], moderate: ["updated"],
};

function readRecord(data: unknown, id: string, mode: RecordMode): Result<ReviewRecord> {
  const parsed = detailResult.safeParse(data);
  if (!parsed.success) return failure(data);
  const { review, version, outcome } = parsed.data;
  if (review.id !== id || !expectedOutcomes[mode].includes(outcome)) return { problem: "INTERNAL_ERROR" };
  return { data: { review, version, created: outcome === "created" } };
}

export async function listAdminReviews(founder: Founder, query: ReviewQuery)
  : Promise<Result<{ items: AdminReview[]; nextCursor: string | null }>> {
  const key = workflowKey();
  if (!key) return { problem: "TEMPORARILY_UNAVAILABLE" };
  const scope = ["admin-reviews", founder.userId, query.state ?? null];
  const position = query.cursor ? readAdminCursor(query.cursor, key, scope) : null;
  if (query.cursor && position === null) return { problem: "INVALID_REQUEST" };
  const { data, error, status } = await founder.client.rpc("list_tc_admin_reviews", {
    p_state: query.state ?? null, p_after_updated_at: position?.[0] ?? null,
    p_after_id: position?.[1] ?? null, p_limit: query.limit,
  });
  if (error) return providerProblem(error, status);
  if (data?.outcome === "invalid") return { problem: "INVALID_REQUEST" };
  const parsed = listResult.safeParse(data);
  if (!parsed.success) return { problem: "INTERNAL_ERROR" };
  const { items, nextPosition } = parsed.data;
  return { data: { items, nextCursor: nextPosition ? writeAdminCursor(nextPosition, key, scope) : null } };
}

export async function readAdminReview(founder: Founder, id: string) {
  const { data, error, status } = await founder.client.rpc("read_tc_admin_review", { p_review_id: id });
  return error ? providerProblem(error, status) : readRecord(data, id, "read");
}

export async function readAdminReviewEvidence(founder: Founder, reviewId: string, evidenceId: string) {
  const storage = evidenceClient();
  if (!storage) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  return deliverReviewDerivative(storage, async () => {
    const { data, error, status } = await founder.client.rpc("read_tc_admin_review_evidence", {
      p_review_id: reviewId, p_evidence_id: evidenceId,
    });
    return error ? providerProblem(error, status) : parseEvidenceSource(data, evidenceId);
  });
}

export async function registerReview(founder: Founder, id: string, input: ReviewEligibility) {
  const { data, error, status } = await founder.client.rpc("register_tc_review_eligibility", {
    p_review_id: id, p_relationship_kind: input.relationshipKind,
    p_mentorship_entry_id: input.mentorshipEntryId ?? null, p_enrolment_id: input.enrolmentId ?? null,
  });
  return error ? providerProblem(error, status) : readRecord(data, id, "register");
}

export async function moderateReview(founder: Founder, id: string, currentVersion: string, decision: ReviewDecision) {
  const { data, error, status } = await founder.client.rpc("moderate_tc_review", {
    p_review_id: id, p_version: currentVersion, p_action: decision.action, p_revision_id: decision.revisionId,
    p_approved_evidence_ids: decision.action === "publish" ? decision.approvedEvidenceIds : null,
  });
  return error ? providerProblem(error, status) : readRecord(data, id, "moderate");
}

export async function issueReviewInvite(founder: Founder, id: string, currentVersion: string)
  : Promise<Result<{ invitation: { reviewId: string; shareUrl: string; expiresAt: string }; version: string }>> {
  const issued = createReviewInvite();
  if (!issued) return { problem: "TEMPORARILY_UNAVAILABLE" };
  const { data, error, status } = await founder.client.rpc("issue_tc_review_invitation", {
    p_review_id: id, p_version: currentVersion, p_token_digest: issued.tokenDigest, p_valid_seconds: issued.validSeconds,
  });
  if (error) return providerProblem(error, status);
  const parsed = inviteResult.safeParse(data);
  if (!parsed.success) return data?.outcome === "invalid" ? { problem: "INTERNAL_ERROR" } : failure(data);
  if (parsed.data.reviewId !== id) return { problem: "INTERNAL_ERROR" };
  const { reviewId, expiresAt, version } = parsed.data;
  return { data: { invitation: { reviewId, expiresAt, shareUrl: issued.shareUrl }, version } };
}
