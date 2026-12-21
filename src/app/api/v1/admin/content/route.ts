import { contentBodyMaxBytes, contentCreateSchema, contentEtag, createAdminContent, founderContentAccess,
  listAdminContent, parseContentQuery } from "@/lib/server/admin-content";
import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";

export const GET = apiHandler(async (response, request: Request) => {
  const caller = await founderContentAccess();
  if (caller.problem) return response.problem(caller.problem);
  const query = parseContentQuery(new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");
  const result = await listAdminContent(caller.access, query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});

export const POST = apiHandler(async (response, request: Request) => {
  const caller = await founderContentAccess();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
  const input = await readJson(request, contentCreateSchema, contentBodyMaxBytes);
  if (input.problem) return response.problem(input.problem);
  const result = await createAdminContent(caller.access, input.data);
  return result.problem ? response.problem(result.problem) : response.json(result.data, 201, { ETag: contentEtag(result.version) });
});
