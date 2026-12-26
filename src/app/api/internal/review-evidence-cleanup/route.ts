import { timingSafeEqual } from "node:crypto";
import { apiHandler } from "@/lib/server/api";
import { reviewEvidenceCleanupConfig, runReviewEvidenceCleanup } from "@/lib/server/review-evidence-cleanup";

export const maxDuration = 60;

export const POST = apiHandler(async (response, request: Request) => {
  const environment = process.env.TC_ENV ?? "local";
  const secret = process.env.TC_REVIEW_EVIDENCE_CLEANUP_SECRET;
  if ((environment !== "local" && environment !== "preview") || !secret || !/^[\x21-\x7e]{32,256}$/.test(secret)) {
    return response.problem("RESOURCE_UNAVAILABLE");
  }

  const expected = Buffer.from(`Bearer ${secret}`);
  const supplied = Buffer.from(request.headers.get("Authorization") ?? "");
  if (supplied.length !== expected.length || !timingSafeEqual(supplied, expected)) return response.problem("ACCESS_DENIED");

  const config = reviewEvidenceCleanupConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  const result = await runReviewEvidenceCleanup(config);
  return result ? response.json(result) : response.problem("TEMPORARILY_UNAVAILABLE");
});
