import { NextResponse, type NextRequest } from "next/server";
import { createAuthClient, isSessionCookie } from "@/lib/server/auth";
import { authConfig } from "@/lib/server/config";

export async function proxy(request: NextRequest) {
  const config = authConfig();
  let response = NextResponse.next({ request });
  if (!config || !request.cookies.getAll().some(({ name }) => isSessionCookie(name))) {
    return response;
  }

  const client = createAuthClient(config, {
    getAll: () => request.cookies.getAll(),
    setAll(changes, headers = {}) {
      for (const { name, value } of changes) request.cookies.set(name, value);
      response = NextResponse.next({ request });
      for (const { name, value, options } of changes) response.cookies.set(name, value, options);
      for (const [name, value] of Object.entries(headers)) response.headers.set(name, value);
    },
  });
  await client.auth.getClaims();
  response.headers.set("Cache-Control", "no-store");
  return response;
}

export const config = { matcher: ["/student/:path*", "/admin/:path*", "/api/v1/admin/:path*", "/api/v1/student/:path*", "/api/v1/auth/session"] };
