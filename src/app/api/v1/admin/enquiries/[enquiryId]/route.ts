import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";
import {
  enquiryEtag, enquiryId, enquiryProjection, enquiryUpdate, enquiryVersion, inboxActor, readEnquiry, updateEnquiry,
} from "@/lib/server/enquiries";

type Context = RouteContext<"/api/v1/admin/enquiries/[enquiryId]">;

export const GET = apiHandler(async (response, _request: Request, context: Context) => {
  const caller = await inboxActor();
  if (caller.problem) return response.problem(caller.problem);
  const id = enquiryId.safeParse((await context.params).enquiryId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");

  const result = await readEnquiry(caller.access, id.data);
  if (result.problem) return response.problem(result.problem);
  return response.json(enquiryProjection(result.data), 200, { ETag: enquiryEtag(result.data) });
});

export const PATCH = apiHandler(async (response, request: Request, context: Context) => {
  const caller = await inboxActor();
  if (caller.problem) return response.problem(caller.problem);
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");

  const id = enquiryId.safeParse((await context.params).enquiryId.toLowerCase());
  if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
  const etag = request.headers.get("If-Match");
  if (!etag) return response.problem("PRECONDITION_REQUIRED");
  if (!/^"[A-Za-z0-9_-]{1,94}"$/.test(etag)) return response.problem("INVALID_REQUEST");
  const input = await readJson(request, enquiryUpdate);
  if (input.problem) return response.problem(input.problem);

  const result = await updateEnquiry(caller.access, id.data, enquiryVersion(etag, id.data), input.data.state);
  if (result.problem) return response.problem(result.problem);
  return response.json(enquiryProjection(result.data), 200, { ETag: enquiryEtag(result.data) });
});
