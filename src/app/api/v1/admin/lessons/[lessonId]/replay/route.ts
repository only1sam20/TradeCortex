import { founderLessonAccess, lessonEtag, lessonId, publishLessonReplay, readLessonVersion,
  replayPublicationSchema, withdrawLessonReplay } from "@/lib/server/admin-lessons";
import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";

type Context = RouteContext<"/api/v1/admin/lessons/[lessonId]/replay">;

async function replayMutation(request: Request, context: Context) {
  const caller = await founderLessonAccess();
  if (caller.problem) return { problem: caller.problem } as const;
  const config = authConfig();
  if (!config) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (!isSameOrigin(request, config.appOrigin)) return { problem: "ACCESS_DENIED" } as const;
  const id = lessonId.safeParse((await context.params).lessonId.toLowerCase());
  if (!id.success) return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const tag = request.headers.get("If-Match");
  if (tag === null) return { problem: "PRECONDITION_REQUIRED" } as const;
  const version = readLessonVersion(tag);
  if (!version) return { problem: "INVALID_REQUEST" } as const;
  return { access: caller.access, id: id.data, version } as const;
}

export const PUT = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await replayMutation(request, context);
  if (caller.problem) return response.problem(caller.problem);
  const input = await readJson(request, replayPublicationSchema, 13000);
  if (input.problem) {
    return response.problem(input.problem === "VALIDATION_FAILED" && input.issues?.some(({ path }) => path[0] === "postUrl")
      ? "INVALID_REPLAY_DESTINATION" : input.problem);
  }
  const result = await publishLessonReplay(caller.access, caller.id, caller.version, input.data.postUrl);
  return result.problem ? response.problem(result.problem) : response.json(result.data, 200, { ETag: lessonEtag(result.version) });
});

export const DELETE = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await replayMutation(request, context);
  if (caller.problem) return response.problem(caller.problem);
  const result = await withdrawLessonReplay(caller.access, caller.id, caller.version);
  return result.problem ? response.problem(result.problem) : response.json(result.data, 200, { ETag: lessonEtag(result.version) });
});
