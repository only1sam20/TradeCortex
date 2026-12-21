import { apiHandler } from "@/lib/server/api";
import { listPublicMentorships, parsePublicMentorshipListQuery } from "@/lib/server/public-mentorships";

export const GET = apiHandler(async (response, request: Request) => {
  const query = parsePublicMentorshipListQuery(new URL(request.url).searchParams);
  if (!query) return response.problem("INVALID_REQUEST");
  const result = await listPublicMentorships(query);
  return result.problem ? response.problem(result.problem) : response.json(result.data);
});
