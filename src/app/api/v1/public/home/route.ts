import { apiHandler } from "@/lib/server/api";
import { readPublicHome } from "@/lib/server/public-home";

export const GET = apiHandler(async (response) => {
  const result = await readPublicHome();
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
