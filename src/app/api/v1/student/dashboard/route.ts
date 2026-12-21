import { apiHandler } from "@/lib/server/api";
import { readStudentDashboard } from "@/lib/server/student-community";
import { studentLessonAccess } from "@/lib/server/student-lessons";

export const GET = apiHandler(async (response) => {
  const caller = await studentLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const result = await readStudentDashboard(caller.access);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
