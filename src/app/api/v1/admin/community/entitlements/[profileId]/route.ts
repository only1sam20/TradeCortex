import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { enrolmentId, founderAdmissionAccess } from "@/lib/server/admissions";
import { authConfig } from "@/lib/server/config";
import { communityGrantInput, grantCommunityEntitlement } from "@/lib/server/student-community";

type Context = RouteContext<"/api/v1/admin/community/entitlements/[profileId]">;

export const PUT = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await founderAdmissionAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const id = enrolmentId.safeParse((await context.params).profileId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const input = await readJson(request, communityGrantInput);
  if (input.problem) return response.problem(input.problem);
  const result = await grantCommunityEntitlement(caller.access, id.data, input.data.eligibleAt);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
