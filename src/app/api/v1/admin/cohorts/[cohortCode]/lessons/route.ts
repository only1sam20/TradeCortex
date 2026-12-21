import { createAdminLesson, founderLessonAccess, lessonBodyMaxBytes, lessonCohortCode, lessonEditSchema,
  lessonEtag, listAdminLessons, parseAdminLessonListQuery } from "@/lib/server/admin-lessons";
import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";

type Context = RouteContext<"/api/v1/admin/cohorts/[cohortCode]/lessons">;

export const GET = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await founderLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const query = parseAdminLessonListQuery((await context.params).cohortCode, new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");
  const result = await listAdminLessons(caller.access, query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});

export const POST = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await founderLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const cohort = lessonCohortCode.safeParse((await context.params).cohortCode);
  if (!cohort.success) return response.problem("INVALID_REQUEST");
  const input = await readJson(request, lessonEditSchema, lessonBodyMaxBytes);
  if (input.problem) return response.problem(input.problem);
  const result = await createAdminLesson(caller.access, cohort.data, input.data);
  return result.problem ? response.problem(result.problem) : response.json(result.data, 201, { ETag: lessonEtag(result.version) });
});
