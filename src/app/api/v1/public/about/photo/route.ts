import { apiHandler } from "@/lib/server/api";
import { readPublicFounderPhoto } from "@/lib/server/public-founder";

export const GET = apiHandler(async (response) => {
  const result = await readPublicFounderPhoto();
  return result.problem ? response.problem(result.problem) : response.binary(result.data.bytes, result.data.contentType);
});
