import { apiHandler } from "@/lib/server/api";
import { readPublicGuide } from "@/lib/server/public-guides";

export const GET = apiHandler(async (response, _request: Request, context: RouteContext<"/api/v1/public/guides/[slug]">) => {
  const result = await readPublicGuide((await context.params).slug);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
