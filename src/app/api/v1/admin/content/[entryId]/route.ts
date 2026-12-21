import { contentEtag, contentId, founderContentAccess, readAdminContent } from "@/lib/server/admin-content";
import { apiHandler } from "@/lib/server/api";

type Context = RouteContext<"/api/v1/admin/content/[entryId]">;

export const GET = apiHandler(async (response, _request: Request, context: Context) => {
  const caller = await founderContentAccess();
  if (caller.problem) return response.problem(caller.problem);
  const id = contentId.safeParse((await context.params).entryId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const result = await readAdminContent(caller.access, id.data);
  return result.problem ? response.problem(result.problem) : response.json(result.data, 200, { ETag: contentEtag(result.version) });
});
