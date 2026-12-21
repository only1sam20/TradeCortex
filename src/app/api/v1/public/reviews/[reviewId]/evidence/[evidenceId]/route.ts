import { apiHandler } from "@/lib/server/api";
import { readPublicReviewEvidence } from "@/lib/server/public-review-evidence";

export const GET = apiHandler(async (response, _request: Request,
  context: RouteContext<"/api/v1/public/reviews/[reviewId]/evidence/[evidenceId]">) => {
  const { reviewId, evidenceId } = await context.params;
  const result = await readPublicReviewEvidence(reviewId, evidenceId);
  return result.problem ? response.problem(result.problem) : response.binary(result.data.bytes, result.data.contentType);
});
