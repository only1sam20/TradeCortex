import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { approvalInput, approveEnrolment, enrolmentEtag, enrolmentProjection,
  founderAdmissionAccess, listEnrolments, parseRosterQuery } from "@/lib/server/admissions";
import { authConfig } from "@/lib/server/config";

export const GET = apiHandler(async (response, request: Request) => {
  const caller = await founderAdmissionAccess();
  if (caller.problem) return response.problem(caller.problem);
  const query = parseRosterQuery(new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");
  const result = await listEnrolments(caller.access, query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});

export const POST = apiHandler(async (response, request: Request) => {
  const caller = await founderAdmissionAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const input = await readJson(request, approvalInput);
  if (input.problem) return response.problem(input.problem);
  const result = await approveEnrolment(caller.access, input.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(enrolmentProjection(result.data), result.created ? 201 : 200, { ETag: enrolmentEtag(result.data) });
});
