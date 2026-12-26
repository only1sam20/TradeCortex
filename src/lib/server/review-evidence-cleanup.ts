import "server-only";

import { z } from "zod";
import { evidenceClient } from "./public-review-evidence";
import { reviewEvidenceMedia } from "./review-evidence-config";

const batchSize = 4;
const extensions = { "image/png": ["png"], "image/jpeg": ["jpg", "jpeg"], "image/webp": ["webp"] } as const;
const retentionSeconds = z.string().regex(/^\d{1,10}$/).transform(Number).pipe(z.number().int().min(0).max(2147483647));
const cleanupPolicy = z.object({ queued: retentionSeconds, pending: retentionSeconds });
const jobSchema = z.strictObject({
  id: z.uuid(), leaseId: z.uuid(), revisionId: z.uuid(),
  originalKey: z.string().max(90).nullable(), displayKey: z.string().max(90).nullable(),
  mediaType: z.string().nullable(),
});
const batchSchema = z.array(z.unknown()).max(batchSize);

export function reviewEvidenceCleanupConfig() {
  const policy = cleanupPolicy.safeParse({
    queued: process.env.TC_REVIEW_EVIDENCE_QUEUED_RETENTION_SECONDS,
    pending: process.env.TC_REVIEW_EVIDENCE_PENDING_RETENTION_SECONDS,
  });
  if (!policy.success) return null;
  const client = evidenceClient();
  return client ? { client, policy: policy.data } : null;
}

function cleanupKeys(job: z.infer<typeof jobSchema>) {
  const suffix = `${job.revisionId}/${job.id}`;
  const media = reviewEvidenceMedia.safeParse(job.mediaType);
  const suffixes: readonly string[] = media.success ? extensions[media.data] : [];
  const keys: string[] = [];
  for (const [folder, key] of [["original", job.originalKey], ["display", job.displayKey]] as const) {
    if (key === null) continue;
    if (!suffixes.some((extension) => key === `${folder}/${suffix}.${extension}`)) return null;
    keys.push(key);
  }
  return keys;
}

export async function runReviewEvidenceCleanup(config: NonNullable<ReturnType<typeof reviewEvidenceCleanupConfig>>) {
  const { client, policy } = config;
  const claim = await client.rpc("claim_tc_review_evidence_cleanup", {
    p_queued_seconds: policy.queued, p_pending_seconds: policy.pending, p_limit: batchSize,
  });
  const batch = batchSchema.safeParse(claim.data);
  if (claim.error || !batch.success) return null;

  const bucket = client.storage.from("review-evidence");
  const results = await Promise.allSettled(batch.data.map(async (value) => {
    const job = jobSchema.safeParse(value);
    if (!job.success) return false;
    const keys = cleanupKeys(job.data);
    if (!keys) return false;
    if (keys.length > 0) {
      // A successful Storage remove may return an empty array when the objects were never written or already removed.
      const removed = await bucket.remove(keys);
      if (removed.error || !Array.isArray(removed.data)) return false;
    }
    const finished = await client.rpc("finish_tc_review_evidence_cleanup", { p_id: job.data.id, p_lease: job.data.leaseId });
    return !finished.error && finished.data === true;
  }));
  const purged = results.filter((result) => result.status === "fulfilled" && result.value).length;
  return { claimed: results.length, purged, deferred: results.length - purged };
}
