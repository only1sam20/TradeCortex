import { apiHandler, isSameOrigin } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";
import { requestStudentClassJoin } from "@/lib/server/student-class";
import { studentCohortCode, studentLessonAccess } from "@/lib/server/student-lessons";

type Context = RouteContext<"/api/v1/student/cohorts/[cohortCode]/telegram/join">;

export const POST = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await studentLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const cohort = studentCohortCode.safeParse((await context.params).cohortCode);
  if (!cohort.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await requestStudentClassJoin(caller.access, cohort.data);
  return result.problem ? response.problem(result.problem) : response.redirect(result.data, 303);
});
