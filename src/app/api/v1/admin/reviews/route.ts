import { apiHandler } from "@/lib/server/api";
import { founderReviewAccess, listAdminReviews, parseReviewQuery } from "@/lib/server/admin-reviews";

export const GET = apiHandler(async (response, request: Request) => {
  const caller = await founderReviewAccess();
  if (caller.problem) return response.problem(caller.problem);
  const query = parseReviewQuery(new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");
  const result = await listAdminReviews(caller.access, query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
