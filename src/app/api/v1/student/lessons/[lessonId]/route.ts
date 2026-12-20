import { apiHandler } from "@/lib/server/api";
import { lessonId, readStudentLesson, studentLessonAccess } from "@/lib/server/student-lessons";

export const GET = apiHandler(async (response, _request: Request, context: RouteContext<"/api/v1/student/lessons/[lessonId]">) => {
  const caller = await studentLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const id = lessonId.safeParse((await context.params).lessonId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await readStudentLesson(caller.access, id.data);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
