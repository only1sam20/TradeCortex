import { apiHandler } from "@/lib/server/api";
import { requestAccess, visitorSession } from "@/lib/server/auth";

export const GET = apiHandler(async (response) => {
  const access = await requestAccess();
  if (access.kind === "rate-limited") return response.problem("RATE_LIMITED");
  if (access.kind === "unavailable") return response.problem("TEMPORARILY_UNAVAILABLE");
  return response.json(access.kind === "account" ? access.session : visitorSession);
});
