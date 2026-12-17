import { apiHandler } from "@/lib/server/api";
import { enrolmentEtag, enrolmentId, enrolmentProjection, founderAdmissionAccess, readEnrolment } from "@/lib/server/admissions";

export const GET = apiHandler(async (response, _request: Request, context: RouteContext<"/api/v1/admin/enrolments/[enrolmentId]">) => {
  const caller = await founderAdmissionAccess();
  if (caller.problem) return response.problem(caller.problem);
  const id = enrolmentId.safeParse((await context.params).enrolmentId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await readEnrolment(caller.access, id.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(enrolmentProjection(result.data), 200, { ETag: enrolmentEtag(result.data) });
});
