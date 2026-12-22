import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";
import { adminReviewId, founderReviewAccess, moderateReview, readAdminReview, readReviewVersion, registerReview,
  reviewDecision, reviewEligibility, reviewEtag } from "@/lib/server/admin-reviews";

type Context = { params: Promise<{ reviewId: string }> };

export const GET = apiHandler(async (response, _request: Request, context: Context) => {
  const caller = await founderReviewAccess();
  if (caller.problem) return response.problem(caller.problem);
  const id = adminReviewId.safeParse((await context.params).reviewId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await readAdminReview(caller.access, id.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(result.data.review, 200, { ETag: reviewEtag(result.data.version) });
});

export const PUT = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await founderReviewAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const id = adminReviewId.safeParse((await context.params).reviewId.toLowerCase());
  if (!id.success) return response.problem("INVALID_REQUEST");
  const input = await readJson(request, reviewEligibility);
  if (input.problem) return response.problem(input.problem);
  const result = await registerReview(caller.access, id.data, input.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(result.data.review, result.data.created ? 201 : 200, { ETag: reviewEtag(result.data.version) });
});

export const PATCH = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await founderReviewAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const id = adminReviewId.safeParse((await context.params).reviewId.toLowerCase());
  if (!id.success) return response.problem("INVALID_REQUEST");
  const tag = request.headers.get("If-Match");
  if (tag === null) return response.problem("PRECONDITION_REQUIRED");
  const current = readReviewVersion(tag);
  if (!current) return response.problem("INVALID_REQUEST");
  const input = await readJson(request, reviewDecision);
  if (input.problem) return response.problem(input.problem);
  const result = await moderateReview(caller.access, id.data, current, input.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(result.data.review, 200, { ETag: reviewEtag(result.data.version) });
});
