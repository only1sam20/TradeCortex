import { apiHandler } from "@/lib/server/api";
import { readPublicProgramme } from "@/lib/server/public-programme";

export const GET = apiHandler(async (response, _request: Request, context: RouteContext<"/api/v1/public/cohorts/[cohortCode]">) => {
  const result = await readPublicProgramme((await context.params).cohortCode);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
