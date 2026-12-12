import { apiHandler, isSameOrigin, readSignIn } from "@/lib/server/api";
import { authForMutation, currentAccess } from "@/lib/server/auth";
import { authConfig } from "@/lib/server/config";

export const POST = apiHandler(async (response, request: Request) => {
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");

  const input = await readSignIn(request);
  if (input.problem) return response.problem(input.problem);

  const auth = await authForMutation(config);
  const { error } = await auth.client.auth.signInWithPassword(input.data);
  if (error) {
    if (error.status === 429) return response.problem("RATE_LIMITED");
    if (error.status === 400 || error.status === 401 || error.status === 422) {
      return response.problem("INVALID_CREDENTIALS");
    }
    return response.problem("TEMPORARILY_UNAVAILABLE");
  }

  const access = await currentAccess(auth.client);
  if (access.kind !== "account") {
    await auth.client.auth.signOut({ scope: "local" });
    if (access.kind === "rate-limited") return response.problem("RATE_LIMITED");
    return response.problem(access.kind === "visitor" ? "INVALID_CREDENTIALS" : "TEMPORARILY_UNAVAILABLE");
  }
  auth.commitCookies();
  return response.json(access.session);
});
