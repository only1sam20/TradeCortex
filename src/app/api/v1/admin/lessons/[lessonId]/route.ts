import { founderLessonAccess, lessonBodyMaxBytes, lessonEditSchema, lessonEtag, lessonId,
  readAdminLesson, readLessonVersion, updateAdminLesson } from "@/lib/server/admin-lessons";
import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";

type Context = RouteContext<"/api/v1/admin/lessons/[lessonId]">;

export const GET = apiHandler(async (response, _request: Request, context: Context) => {
  const caller = await founderLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const id = lessonId.safeParse((await context.params).lessonId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await readAdminLesson(caller.access, id.data);
  return result.problem ? response.problem(result.problem) : response.json(result.data, 200, { ETag: lessonEtag(result.version) });
});

export const PUT = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await founderLessonAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const id = lessonId.safeParse((await context.params).lessonId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const tag = request.headers.get("If-Match");
  if (tag === null) return response.problem("PRECONDITION_REQUIRED");
  const version = readLessonVersion(tag);
  if (!version) return response.problem("INVALID_REQUEST");
  const input = await readJson(request, lessonEditSchema, lessonBodyMaxBytes);
  if (input.problem) return response.problem(input.problem);
  const result = await updateAdminLesson(caller.access, id.data, version, input.data);
  return result.problem ? response.problem(result.problem) : response.json(result.data, 200, { ETag: lessonEtag(result.version) });
});
