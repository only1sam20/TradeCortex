import "server-only";

import { randomUUID } from "node:crypto";
import { z } from "zod";

const problems = {
  INVALID_REQUEST: [400, "Invalid request"],
  INVALID_CREDENTIALS: [401, "Email or password is incorrect"],
  ACCESS_DENIED: [403, "Access denied"],
  UNSUPPORTED_MEDIA_TYPE: [415, "Send JSON for this request"],
  VALIDATION_FAILED: [422, "Check the email and password fields"],
  RATE_LIMITED: [429, "Too many requests. Try again shortly"],
  INTERNAL_ERROR: [500, "An unexpected error occurred"],
  TEMPORARILY_UNAVAILABLE: [503, "The account service is temporarily unavailable"],
} as const;

type ProblemCode = keyof typeof problems;

function apiResponse() {
  const requestId = randomUUID();
  const base = { "Cache-Control": "no-store", "X-Request-Id": requestId };

  return {
    json(payload: unknown) {
      return Response.json(payload, { headers: base });
    },
    empty() {
      return new Response(null, { status: 204, headers: base });
    },
    problem(code: ProblemCode) {
      const [status, title] = problems[code];
      const headers = new Headers(base);
      headers.set("Content-Type", "application/problem+json");
      if (status === 401) headers.set("WWW-Authenticate", 'Session realm="TradeCortex"');
      if (status === 429) headers.set("Retry-After", "60");

      return Response.json({ type: "about:blank", title, status, code, requestId }, { status, headers });
    },
  };
}

export function accountHandler(handler: (request: Request, response: ReturnType<typeof apiResponse>) => Promise<Response>) {
  return async (request: Request) => {
    const response = apiResponse();
    try {
      return await handler(request, response);
    } catch {
      return response.problem("INTERNAL_ERROR");
    }
  };
}

export function isSameOrigin(request: Request, expectedOrigin: string) {
  const origin = request.headers.get("origin");
  if (origin !== null) return origin === expectedOrigin;

  const referer = request.headers.get("referer");
  if (!referer) return false;
  try {
    const url = new URL(referer);
    return (url.protocol === "http:" || url.protocol === "https:")
      && !url.username && !url.password && url.origin === expectedOrigin;
  } catch {
    return false;
  }
}

const signInInput = z.strictObject({
  email: z.email().max(254),
  password: z.string().min(1).max(256),
});

export async function readSignIn(request: Request) {
  const contentType = request.headers.get("content-type")?.split(";", 1)[0].trim().toLowerCase();
  if (contentType !== "application/json") return { problem: "UNSUPPORTED_MEDIA_TYPE" } as const;
  if (!request.body) return { problem: "INVALID_REQUEST" } as const;

  const reader = request.body.getReader();
  const buffer = new Uint8Array(4096);
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (size + value.byteLength > buffer.byteLength) {
        await reader.cancel();
        return { problem: "INVALID_REQUEST" } as const;
      }
      buffer.set(value, size);
      size += value.byteLength;
    }
    const input: unknown = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(buffer.subarray(0, size)));
    const result = signInInput.safeParse(input);
    return result.success ? { data: result.data } : { problem: "VALIDATION_FAILED" } as const;
  } catch {
    return { problem: "INVALID_REQUEST" } as const;
  } finally {
    reader.releaseLock();
  }
}
