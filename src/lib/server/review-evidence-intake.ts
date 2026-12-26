import "server-only";

import { timingSafeEqual } from "node:crypto";
import { z } from "zod";
import { accountService, checkAccountRate } from "./account-flow";
import { apiHandler, isSameOrigin, readJson, type ProblemCode } from "./api";
import { reviewEvidenceLimits, reviewEvidenceMedia, type ReviewEvidenceMedia } from "./review-evidence-config";
import { makeReviewDerivative } from "./review-image-derivative";
import { readBoundedReviewImage, reviewDerivativeLimit } from "./review-image-bytes";
import { readReviewProof } from "./review-invite";
import { currentEvidence, reviewConfig } from "./review-submission";

const bucketName = "review-evidence";
const reservationSeconds = 15 * 60;
const uploadHoldMilliseconds = 125 * 60 * 1000;
const idSchema = z.uuid();
const imageExtension = { "image/png": "png", "image/jpeg": "jpg", "image/webp": "webp" } as const;
const reservationInput = z.strictObject({
  mediaType: z.string().min(1).max(100).regex(/^image\/[a-z0-9.+-]+$/), sizeBytes: z.number().int().positive(),
});
const reservation = z.strictObject({ outcome: z.literal("reserved"), originalKey: z.string(), reservationExpiresAt: z.iso.datetime() });
const claim = z.strictObject({ outcome: z.literal("verifying"), verificationId: idSchema,
  originalKey: z.string(), displayKey: z.string(), mediaType: reviewEvidenceMedia,
  sizeBytes: z.number().int().positive(),
});
const settled = z.strictObject({ outcome: z.enum(["ready", "rejected"]), evidence: currentEvidence });
const failedOutcomes = {
  unavailable: "CAPABILITY_UNAVAILABLE", missing: "RESOURCE_UNAVAILABLE", invalid: "VALIDATION_FAILED",
  conflict: "EVIDENCE_RESERVATION_CONFLICT", limit_reached: "EVIDENCE_LIMIT_REACHED",
} as const satisfies Record<string, ProblemCode>;

type EvidenceRoute = { params: Promise<{ evidenceId: string }> };

function evidenceProblem(data: unknown, status: number): ProblemCode {
  if (status === 429) return "RATE_LIMITED";
  const outcome = data && typeof data === "object" && "outcome" in data ? data.outcome : null;
  return typeof outcome === "string" && Object.hasOwn(failedOutcomes, outcome)
    ? failedOutcomes[outcome as keyof typeof failedOutcomes] : "TEMPORARILY_UNAVAILABLE";
}

async function evidenceRequest(request: Request, context: EvidenceRoute) {
  const config = reviewConfig();
  if (!config) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (!isSameOrigin(request, config.flow.auth.appOrigin)) return { problem: "ACCESS_DENIED" } as const;
  const proof = await readReviewProof(config.flow);
  if (!proof) return { problem: "CAPABILITY_UNAVAILABLE" } as const;
  if (proof.version !== config.consent.version) return { problem: "CONSENT_NOTICE_CHANGED" } as const;
  const id = idSchema.safeParse((await context.params).evidenceId.toLowerCase());
  if (!id.success) return { problem: request.method === "PUT" ? "INVALID_REQUEST" : "RESOURCE_UNAVAILABLE" } as const;
  const rate = await checkAccountRate(config.flow, request, "review_evidence", proof.digest);
  if (rate.problem) return { problem: rate.problem, retryAfter: rate.retryAfter } as const;
  return {
    service: accountService(config.flow), scope: { p_token_digest: proof.digest, p_evidence_id: id.data },
  } as const;
}

function validateObjectKey(value: string, prefix: "display" | "original", id: string, mediaType: ReviewEvidenceMedia) {
  const [folder, owner, name, extra] = value.split("/");
  return folder === prefix && idSchema.safeParse(owner).success && name === `${id}.${imageExtension[mediaType]}` && extra === undefined;
}

function storageExpiry(token: string) {
  if (token.length > 4000) return null;
  const payload = token.split(".")[1];
  if (!payload) return null;
  try {
    const result = z.object({ exp: z.number().int().positive() })
      .safeParse(JSON.parse(Buffer.from(payload, "base64url").toString("utf8")));
    return result.success ? new Date(result.data.exp * 1000) : null;
  } catch {
    return null;
  }
}

export const reserveEvidence = apiHandler(async (response, request: Request, context: EvidenceRoute) => {
  const caller = await evidenceRequest(request, context);
  if (caller.problem) return response.problem(caller.problem, { retryAfter: caller.retryAfter });
  const limits = reviewEvidenceLimits();
  if (!limits) return response.problem("TEMPORARILY_UNAVAILABLE");
  const input = await readJson(request, reservationInput);
  if (input.problem) return response.problem(input.problem);
  const { mediaType, sizeBytes } = input.data;
  const media = reviewEvidenceMedia.safeParse(mediaType);
  if (!media.success || !limits.mediaTypes.includes(media.data) || sizeBytes > limits.maxBytes) return response.problem("VALIDATION_FAILED");

  const { data, status } = await caller.service.rpc("reserve_tc_review_evidence", {
    ...caller.scope, p_media_type: media.data, p_size_bytes: sizeBytes, p_max_bytes: limits.maxBytes,
    p_max_count: limits.maxCount, p_reservation_seconds: reservationSeconds,
  });
  const result = reservation.safeParse(data);
  if (!result.success) return response.problem(evidenceProblem(data, status));
  const { originalKey, reservationExpiresAt } = result.data;
  const id = caller.scope.p_evidence_id;
  if (!validateObjectKey(originalKey, "original", id, media.data)) return response.problem("INTERNAL_ERROR");

  // Protect cleanup before asking Storage to issue a grant, including an ambiguous provider response.
  const holdUntil = new Date(Date.now() + uploadHoldMilliseconds);
  const marked = await caller.service.rpc("record_tc_review_evidence_grant", {
    ...caller.scope, p_upload_grant_expires_at: holdUntil.toISOString(),
  });
  if (marked.data?.outcome !== "recorded") return response.problem(evidenceProblem(marked.data, marked.status));
  const grant = await caller.service.storage.from(bucketName).createSignedUploadUrl(originalKey, { upsert: false });
  if (grant.error || !grant.data || grant.data.path !== originalKey) return response.problem("TEMPORARILY_UNAVAILABLE");
  const expires = storageExpiry(grant.data.token);
  if (!expires || !Number.isFinite(expires.getTime()) || expires.getTime() <= Date.now() || expires > holdUntil) {
    return response.problem("TEMPORARILY_UNAVAILABLE");
  }
  return response.json({ id, bucket: bucketName, objectPath: originalKey, uploadToken: grant.data.token,
    reservationExpiresAt, uploadGrantExpiresAt: expires.toISOString() });
});

export const discardEvidence = apiHandler(async (response, request: Request, context: EvidenceRoute) => {
  const caller = await evidenceRequest(request, context);
  if (caller.problem) return response.problem(caller.problem, { retryAfter: caller.retryAfter });
  const result = await caller.service.rpc("discard_tc_review_evidence", caller.scope);
  return result.data?.outcome === "discarded" ? response.empty() : response.problem(evidenceProblem(result.data, result.status));
});

export const verifyEvidence = apiHandler(async (response, request: Request, context: EvidenceRoute) => {
  const caller = await evidenceRequest(request, context);
  if (caller.problem) return response.problem(caller.problem, { retryAfter: caller.retryAfter });
  const limits = reviewEvidenceLimits();
  if (!limits) return response.problem("TEMPORARILY_UNAVAILABLE");
  const result = await caller.service.rpc("claim_tc_review_evidence", caller.scope);
  const earlier = settled.safeParse(result.data);
  if (earlier.success) return earlier.data.outcome === "ready" ? response.json(earlier.data.evidence) : response.problem("EVIDENCE_INVALID");
  const selected = claim.safeParse(result.data);
  if (!selected.success) return response.problem(evidenceProblem(result.data, result.status));

  const { originalKey, displayKey, mediaType, sizeBytes, verificationId } = selected.data;
  const id = caller.scope.p_evidence_id;
  const finish = (outcome: "ready" | "rejected" | "retry", actualBytes: number | null = null) =>
    caller.service.rpc("finish_tc_review_evidence", {
      ...caller.scope, p_verification_id: verificationId, p_result: outcome, p_actual_size_bytes: actualBytes,
    });
  const reject = async () => {
    const rejected = await finish("rejected");
    return rejected.data?.outcome === "rejected" ? response.problem("EVIDENCE_INVALID")
      : response.problem(evidenceProblem(rejected.data, rejected.status));
  };
  if (!validateObjectKey(originalKey, "original", id, mediaType) || !validateObjectKey(displayKey, "display", id, mediaType)
    || originalKey.split("/")[1] !== displayKey.split("/")[1]) return response.problem("INTERNAL_ERROR");
  if (!limits.mediaTypes.includes(mediaType) || sizeBytes > limits.maxBytes) return reject();

  const bucket = caller.service.storage.from(bucketName);
  const original = await bucket.download(originalKey).asStream();
  if (original.error || !original.data) {
    await finish("retry");
    if (original.error?.status === 429) return response.problem("RATE_LIMITED");
    return response.problem(original.error?.status === 404 || original.error?.statusCode === "404"
      ? "UPLOAD_PENDING" : "TEMPORARILY_UNAVAILABLE");
  }
  const bytes = await readBoundedReviewImage(original.data, sizeBytes).catch(() => null);
  if (!bytes || bytes.length !== sizeBytes) return reject();
  const derivative = await makeReviewDerivative(bytes, mediaType, limits.maxPixels);
  if (!derivative) return reject();
  const upload = await bucket.upload(displayKey, derivative, { contentType: mediaType, cacheControl: "0", upsert: false });
  if (upload.error) {
    if (upload.error.status === 409 || upload.error.statusCode === "409") {
      const persisted = await bucket.download(displayKey).asStream();
      const previous = persisted.data ? await readBoundedReviewImage(persisted.data, reviewDerivativeLimit).catch(() => null) : null;
      if (!previous || previous.length !== derivative.length || !timingSafeEqual(previous, derivative)) return reject();
    } else {
      await finish("retry");
      return response.problem(upload.error.status === 429 ? "RATE_LIMITED" : "TEMPORARILY_UNAVAILABLE");
    }
  }
  const committed = await finish("ready", bytes.length);
  const verified = settled.safeParse(committed.data);
  return verified.success && verified.data.outcome === "ready" ? response.json(verified.data.evidence)
    : response.problem(evidenceProblem(committed.data, committed.status));
});
