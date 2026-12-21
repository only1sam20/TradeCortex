import { apiHandler, readJson } from "@/lib/server/api";
import { enrolmentControlAccess, enrolmentEtag, enrolmentProjection,
  membershipDecisionInput, recordTelegramMembership } from "@/lib/server/admissions";

type Context = RouteContext<"/api/v1/admin/enrolments/[enrolmentId]/telegram-membership">;

export const PUT = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await enrolmentControlAccess(request, (await context.params).enrolmentId);
  if (caller.problem) return response.problem(caller.problem);
  const input = await readJson(request, membershipDecisionInput);
  if (input.problem) return response.problem(input.problem);
  const result = await recordTelegramMembership(caller.access, caller.id, caller.version, input.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(enrolmentProjection(result.data), 200, { ETag: enrolmentEtag(result.data) });
});
