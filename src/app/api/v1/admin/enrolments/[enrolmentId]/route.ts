import { apiHandler, readJson } from "@/lib/server/api";
import { enrolmentControlAccess, enrolmentEtag, enrolmentId, enrolmentProjection, enrolmentUpdateInput,
  founderAdmissionAccess, readEnrolment, updateEnrolmentState } from "@/lib/server/admissions";

type Context = RouteContext<"/api/v1/admin/enrolments/[enrolmentId]">;

export const GET = apiHandler(async (response, _request: Request, context: Context) => {
  const caller = await founderAdmissionAccess();
  if (caller.problem) return response.problem(caller.problem);
  const id = enrolmentId.safeParse((await context.params).enrolmentId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await readEnrolment(caller.access, id.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(enrolmentProjection(result.data), 200, { ETag: enrolmentEtag(result.data) });
});

export const PATCH = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await enrolmentControlAccess(request, (await context.params).enrolmentId);
  if (caller.problem) return response.problem(caller.problem);
  const input = await readJson(request, enrolmentUpdateInput);
  if (input.problem) return response.problem(input.problem);
  const result = await updateEnrolmentState(caller.access, caller.id, caller.version, input.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(enrolmentProjection(result.data), 200, { ETag: enrolmentEtag(result.data) });
});
