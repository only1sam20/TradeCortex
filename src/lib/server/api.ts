import "server-only";

import { randomUUID } from "node:crypto";
import { z } from "zod";

const problems = {
  INVALID_REQUEST: [400, "Invalid request"],
  INVALID_CREDENTIALS: [401, "Email or password is incorrect"],
  SIGN_IN_REQUIRED: [401, "Sign in to continue"],
  ACCESS_DENIED: [403, "Access denied"],
  RESOURCE_UNAVAILABLE: [404, "Resource unavailable"],
  STATE_CONFLICT: [409, "This action is unavailable for the current state"],
  GROUP_APPROVAL_REQUIRED: [409, "Group approval is required"],
  GROUP_INVITE_UNAVAILABLE: [409, "The class group invitation is unavailable"],
  LIVE_LINK_PENDING: [409, "The live class link is pending"],
  COMMUNITY_INVITE_UNAVAILABLE: [409, "The community invitation is unavailable"],
  CONSENT_REQUIRED: [409, "Current publication consent is required"],
  CONSENT_NOTICE_CHANGED: [409, "Read the current consent notice and make your choice again"],
  EVIDENCE_NOT_READY: [409, "One or more evidence items are unavailable for submission"],
  EVIDENCE_LIMIT_REACHED: [409, "This review has reached its attachment limit"],
  EVIDENCE_RESERVATION_CONFLICT: [409, "The evidence reservation is unavailable. Refresh the form and try again"],
  EVIDENCE_INVALID: [422, "The image did not pass validation"],
  UPLOAD_PENDING: [409, "The image upload is still pending"],
  REPLAY_PENDING: [409, "This replay is pending"],
  REPLAY_OUTSIDE_ACCESS_PERIOD: [409, "This replay is outside your access period"],
  INVALID_REPLAY_DESTINATION: [422, "Check the private Telegram replay link"],
  SIGN_IN_TO_CONTINUE: [409, "Sign in with the invited account to continue setup"],
  SETUP_IN_PROGRESS: [409, "Account setup is already in progress. Try again shortly"],
  REPLACEMENT_REQUIRED: [409, "Queue a replacement invitation to continue"],
  FACTOR_ENROLMENT_UNAVAILABLE: [409, "Authenticator setup is unavailable for this account"],
  FACTOR_CHALLENGE_UNAVAILABLE: [409, "The authenticator challenge or code is unavailable"],
  CAPABILITY_UNAVAILABLE: [410, "The invitation or recovery proof is no longer available"],
  STALE_RECORD: [412, "The record has changed. Reload it and try again"],
  UNSUPPORTED_MEDIA_TYPE: [415, "Send JSON for this request"],
  VALIDATION_FAILED: [422, "Check the submitted fields"],
  PRECONDITION_REQUIRED: [428, "Open the current record and try again"],
  RATE_LIMITED: [429, "Too many requests. Try again shortly"],
  INTERNAL_ERROR: [500, "An unexpected error occurred"],
  TEMPORARILY_UNAVAILABLE: [503, "The service is temporarily unavailable"],
} as const;

export type ProblemCode = keyof typeof problems;

type FieldError = { field: string; message: string };

function apiResponse() {
  const requestId = randomUUID();
  const base = { "Cache-Control": "no-store", "X-Request-Id": requestId };

  return {
    json(payload: unknown, status = 200, extraHeaders?: Record<string, string>) {
      return Response.json(payload, { status, headers: { ...extraHeaders, ...base } });
    },
    binary(payload: BodyInit, contentType: string) {
      return new Response(payload, { headers: { ...base, "Content-Type": contentType, "X-Content-Type-Options": "nosniff" } });
    },
    empty() {
      return new Response(null, { status: 204, headers: base });
    },
    redirect(location: string, status: 302 | 303 = 302) {
      return new Response(null, { status, headers: { ...base, Location: location, "Referrer-Policy": "no-referrer" } });
    },
    problem(code: ProblemCode, options?: { retryAfter?: number; invalidFields?: FieldError[] }) {
      const [status, title] = problems[code];
      const headers = new Headers(base);
      headers.set("Content-Type", "application/problem+json");
      if (status === 401) headers.set("WWW-Authenticate", 'Session realm="TradeCortex"');
      if (status === 429) headers.set("Retry-After", String(options?.retryAfter ?? 60));

      return Response.json({ type: "about:blank", title, status, code, requestId,
        ...(options?.invalidFields?.length ? { invalidFields: options.invalidFields } : {}),
      }, { status, headers });
    },
  };
}

export function apiHandler<Arguments extends unknown[]>(
  handler: (response: ReturnType<typeof apiResponse>, ...args: Arguments) => Promise<Response>,
) {
  return async (...args: Arguments) => {
    const response = apiResponse();
    try {
      return await handler(response, ...args);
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

export async function readJson<Schema extends z.ZodType>(request: Request, schema: Schema, maxBytes = 4096) {
  const contentType = request.headers.get("content-type")?.split(";", 1)[0].trim().toLowerCase();
  if (contentType !== "application/json") return { problem: "UNSUPPORTED_MEDIA_TYPE" } as const;
  if (!request.body) return { problem: "INVALID_REQUEST" } as const;

  const reader = request.body.getReader();
  const buffer = new Uint8Array(maxBytes);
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
    const result = schema.safeParse(input);
    return result.success ? { data: result.data } : { problem: "VALIDATION_FAILED", issues: result.error.issues } as const;
  } catch {
    return { problem: "INVALID_REQUEST" } as const;
  } finally {
    reader.releaseLock();
  }
}

export function readSignIn(request: Request) {
  return readJson(request, signInInput);
}
