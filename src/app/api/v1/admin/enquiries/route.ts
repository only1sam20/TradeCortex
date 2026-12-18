import { apiHandler } from "@/lib/server/api";
import { inboxActor, listEnquiries, parseInboxQuery } from "@/lib/server/enquiries";

export const GET = apiHandler(async (response, request: Request) => {
  const caller = await inboxActor();
  if (caller.problem) return response.problem(caller.problem);
  const query = parseInboxQuery(new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");

  const result = await listEnquiries(caller.access, query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
