import { apiHandler } from "@/lib/server/api";
import { listStudentLessons, parseStudentLessonListQuery, studentLessonAccess } from "@/lib/server/student-lessons";

export const GET = apiHandler(async (response, request: Request, context: RouteContext<"/api/v1/student/cohorts/[cohortCode]/lessons">) => {
  const caller = await studentLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const query = parseStudentLessonListQuery((await context.params).cohortCode, new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");
  const result = await listStudentLessons(caller.access, query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
