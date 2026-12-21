import { apiHandler } from "@/lib/server/api";
import { openStudentLiveLesson } from "@/lib/server/student-class";
import { lessonId, studentLessonAccess } from "@/lib/server/student-lessons";

type Context = RouteContext<"/api/v1/student/lessons/[lessonId]/join">;

export const GET = apiHandler(async (response, _request: Request, context: Context) => {
  const caller = await studentLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const id = lessonId.safeParse((await context.params).lessonId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await openStudentLiveLesson(caller.access, id.data);
  return result.problem ? response.problem(result.problem) : response.redirect(result.data);
});
