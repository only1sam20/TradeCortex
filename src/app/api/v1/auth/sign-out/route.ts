import { apiHandler, isSameOrigin } from "@/lib/server/api";
import { authForMutation } from "@/lib/server/auth";
import { authConfig } from "@/lib/server/config";

export const POST = apiHandler(async (response, request: Request) => {
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");

  const auth = await authForMutation(config);
  try {
    const { error } = await auth.client.auth.signOut({ scope: "local" });
    if (!error || error.name === "AuthSessionMissingError") return response.empty();
    return response.problem(error.status === 429 ? "RATE_LIMITED" : "TEMPORARILY_UNAVAILABLE");
  } finally {
    auth.clearBrowserSession();
    auth.commitCookies();
  }
});
