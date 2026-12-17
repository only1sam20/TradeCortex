import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { enrolmentEtag, enrolmentId, enrolmentProjection, founderAdmissionAccess,
  invitationAction, readEnrolmentVersion, recoverInvitation } from "@/lib/server/admissions";
import { authConfig } from "@/lib/server/config";

type Context = RouteContext<"/api/v1/admin/enrolments/[enrolmentId]/invitation">;

export const POST = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await founderAdmissionAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const id = enrolmentId.safeParse((await context.params).enrolmentId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const tag = request.headers.get("If-Match");
  if (!tag) return response.problem("PRECONDITION_REQUIRED");
  const version = readEnrolmentVersion(tag);
  if (!version) return response.problem("INVALID_REQUEST");
  const input = await readJson(request, invitationAction);
  if (input.problem) return response.problem(input.problem);
  const result = await recoverInvitation(caller.access, id.data, version, input.data.action);
  if (result.problem) return response.problem(result.problem);
  return response.json(enrolmentProjection(result.data), 202, { ETag: enrolmentEtag(result.data) });
});
