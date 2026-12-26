import { apiHandler } from "@/lib/server/api";
import { adminReviewId, founderReviewAccess, readAdminReviewEvidence } from "@/lib/server/admin-reviews";

type Context = { params: Promise<{ reviewId: string; evidenceId: string }> };

export const GET = apiHandler(async (response, _request: Request, context: Context) => {
  const caller = await founderReviewAccess();
  if (caller.problem) return response.problem(caller.problem);
  const ids = await context.params;
  const reviewId = adminReviewId.safeParse(ids.reviewId.toLowerCase());
  const evidenceId = adminReviewId.safeParse(ids.evidenceId.toLowerCase());
  if (!reviewId.success || !evidenceId.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await readAdminReviewEvidence(caller.access, reviewId.data, evidenceId.data);
  return result.problem ? response.problem(result.problem) : response.binary(result.data.bytes, result.data.contentType);
});
