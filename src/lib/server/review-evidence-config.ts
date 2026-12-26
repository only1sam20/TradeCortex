import "server-only";

import { z } from "zod";
import { authConfig } from "./config";

export const reviewEvidenceMedia = z.enum(["image/png", "image/jpeg", "image/webp"]);
export type ReviewEvidenceMedia = z.infer<typeof reviewEvidenceMedia>;

const limits = z.strictObject({
  mediaTypes: z.array(reviewEvidenceMedia).min(1).refine((values) => new Set(values).size === values.length),
  maxBytes: z.number().int().min(1).max(16 * 1024 * 1024),
  maxCount: z.number().int().min(1).max(12),
  maxPixels: z.number().int().min(1).max(24000000),
});

export function reviewEvidenceLimits() {
  const result = limits.safeParse({
    mediaTypes: process.env.TC_REVIEW_EVIDENCE_MEDIA_TYPES?.split(",").map((value) => value.trim()),
    maxBytes: Number(process.env.TC_REVIEW_EVIDENCE_MAX_BYTES),
    maxCount: Number(process.env.TC_REVIEW_EVIDENCE_MAX_COUNT),
    maxPixels: Number(process.env.TC_REVIEW_EVIDENCE_MAX_PIXELS),
  });
  return result.success ? result.data : null;
}

export function reviewEvidenceBrowserConfig() {
  const auth = authConfig();
  return auth && reviewEvidenceLimits() ? { url: auth.url, publishableKey: auth.key } : null;
}
