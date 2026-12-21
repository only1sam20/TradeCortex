import { apiHandler } from "@/lib/server/api";
import { listPublicReviews, parsePublicReviewListQuery } from "@/lib/server/public-reviews";

export const GET = apiHandler(async (response, request: Request) => {
  const query = parsePublicReviewListQuery(new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");
  const result = await listPublicReviews(query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
