import { apiHandler, isSameOrigin } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";
import { issueCommunityInvite } from "@/lib/server/student-community";
import { studentLessonAccess } from "@/lib/server/student-lessons";

export const POST = apiHandler(async (response, request: Request) => {
  const caller = await studentLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const result = await issueCommunityInvite(caller.access);
  return result.problem ? response.problem(result.problem) : response.redirect(result.data, 303);
});
