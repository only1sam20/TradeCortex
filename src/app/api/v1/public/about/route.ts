import { apiHandler } from "@/lib/server/api";
import { readPublicFounder } from "@/lib/server/public-founder";

export const GET = apiHandler(async (response) => {
  const result = await readPublicFounder();
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
