import { apiHandler } from "@/lib/server/api";
import { listPublicGuides, parsePublicGuideListQuery } from "@/lib/server/public-guides";

export const GET = apiHandler(async (response, request: Request) => {
  const query = parsePublicGuideListQuery(new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");
  const result = await listPublicGuides(query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
