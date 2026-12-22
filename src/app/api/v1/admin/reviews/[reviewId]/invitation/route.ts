import { apiHandler, isSameOrigin } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";
import { adminReviewId, founderReviewAccess, issueReviewInvite, readReviewVersion, reviewEtag } from "@/lib/server/admin-reviews";

type Context = { params: Promise<{ reviewId: string }> };

export const POST = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await founderReviewAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const id = adminReviewId.safeParse((await context.params).reviewId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const tag = request.headers.get("If-Match");
  if (tag === null) return response.problem("PRECONDITION_REQUIRED");
  const current = readReviewVersion(tag);
  if (!current) return response.problem("STALE_RECORD");
  const result = await issueReviewInvite(caller.access, id.data, current);
  if (result.problem) return response.problem(result.problem);
  return response.json(result.data.invitation, 201, { ETag: reviewEtag(result.data.version) });
});
