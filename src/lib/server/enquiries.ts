import "server-only";

import { createHmac, timingSafeEqual } from "node:crypto";
import { isIP } from "node:net";
import { createClient } from "@supabase/supabase-js";
import { z } from "zod";
import { enquiryLimits, enquiryStates, type EnquiryState } from "@/lib/enquiries";
import type { ProblemCode } from "./api";
import { requestAccess } from "./auth";
import { authConfig } from "./config";

function textField(limit: number) {
  return z.string().trim().min(1).refine((value) => value.isWellFormed()
    && !value.includes("\0") && Array.from(value).length <= limit);
}

export const enquiryForm = z.strictObject({
  name: textField(enquiryLimits.name),
  email: z.string().trim().toLowerCase().pipe(z.email().max(enquiryLimits.email)),
  message: textField(enquiryLimits.message),
});

export const enquiryUpdate = z.strictObject({ state: z.enum(["reviewed", "closed"]) });
export const enquiryId = z.uuid();
const stateSchema = z.enum(enquiryStates);
const receiptTime = z.iso.datetime();
const enquiryRow = z.strictObject({
  id: enquiryId,
  name: z.string(),
  email: z.string(),
  message: z.string(),
  receivedAt: receiptTime,
  state: stateSchema,
  enrolmentId: enquiryId.nullable(),
  version: z.number().int().min(1).max(2147483647),
});

type EnquiryRow = z.infer<typeof enquiryRow>;
type Failure = { problem: ProblemCode };

function workflowKey() {
  const value = process.env.TC_WORKFLOW_SECRET;
  return value && /^[a-f0-9]{64}$/i.test(value) ? Buffer.from(value, "hex") : null;
}

function enquiryIntakeConfig() {
  // Live collection starts once the approved notice and retention policy are in place.
  if (process.env.TC_ENV === "production") return null;
  const auth = authConfig();
  const secret = process.env.SUPABASE_SECRET_KEY;
  const key = workflowKey();
  return auth && secret?.startsWith("sb_secret_") && key ? { auth, secret, key } : null;
}

export function enquiriesAvailable() {
  return enquiryIntakeConfig() !== null;
}

export async function recordEnquiry(request: Request, enquiry: z.infer<typeof enquiryForm>) {
  const config = enquiryIntakeConfig();
  if (!config) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;

  const local = (process.env.TC_ENV ?? "local") === "local";
  const address = local ? "127.0.0.1" : process.env.VERCEL === "1" ? request.headers.get("x-vercel-forwarded-for") : null;
  if (!address || !isIP(address)) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;

  const digest = (purpose: string, value: string) => createHmac("sha256", config.key)
    .update(JSON.stringify([purpose, value])).digest("hex");
  const client = createClient(config.auth.url, config.secret, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const { data, error, status } = await client.rpc("submit_tc27_enquiry", {
    p_name: enquiry.name,
    p_email: enquiry.email,
    p_message: enquiry.message,
    p_network: digest("enquiry-network", address),
    p_sender: digest("enquiry-email", enquiry.email),
  });
  if (error) return providerProblem(error, status);

  const result = z.union([
    z.strictObject({ receivedAt: receiptTime }),
    z.strictObject({ retryAfter: z.number().int().positive() }),
  ]).safeParse(data);
  if (!result.success) return { problem: "INTERNAL_ERROR" } as const;
  if ("retryAfter" in result.data) return { problem: "RATE_LIMITED", retryAfter: result.data.retryAfter } as const;
  return { data: { status: "received", receivedAt: result.data.receivedAt } } as const;
}

function providerProblem(error: { code: string }, status: number): Failure {
  if (status === 429) return { problem: "RATE_LIMITED" };
  if (error.code === "42501") return { problem: "ACCESS_DENIED" };
  if (error.code === "22023") return { problem: "VALIDATION_FAILED" };
  if (status === 0 || status >= 500 || error.code === "PGRST202") return { problem: "TEMPORARILY_UNAVAILABLE" };
  return { problem: "INTERNAL_ERROR" };
}

export async function inboxActor() {
  const access = await requestAccess();
  if (access.kind === "visitor") return { problem: "SIGN_IN_REQUIRED" } as const;
  if (access.kind === "rate-limited") return { problem: "RATE_LIMITED" } as const;
  if (access.kind !== "account") return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (access.session.actor !== "founder_admin" || access.session.assuranceLevel !== "aal2" || !access.session.verifiedFactors.length) {
    return { problem: "ACCESS_DENIED" } as const;
  }
  return { access } as const;
}

type Founder = NonNullable<Awaited<ReturnType<typeof inboxActor>>["access"]>;

const inboxQuery = z.strictObject({
  state: stateSchema.optional(),
  cursor: z.string().min(1).max(512).optional(),
  limit: z.string().regex(/^\d{1,2}$/).transform(Number).pipe(z.number().int().min(1).max(50)).optional(),
});

export function parseInboxQuery(params: URLSearchParams) {
  const values = Object.fromEntries(params);
  if ([...params].length !== Object.keys(values).length) return null;
  const result = inboxQuery.safeParse(values);
  return result.success ? { ...result.data, limit: result.data.limit ?? 20 } : null;
}

const cursorRow = z.tuple([receiptTime, enquiryId]);

function cursorSignature(key: Buffer, subject: string, state: EnquiryState | undefined, payload: string) {
  return createHmac("sha256", key).update(JSON.stringify(["enquiry-cursor", subject, state ?? null, payload])).digest();
}

function decodeCursor(token: string, key: Buffer, subject: string, state?: EnquiryState) {
  const match = /^([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]{43})$/.exec(token);
  if (!match) return null;
  const signature = Buffer.from(match[2], "base64url");
  if (!timingSafeEqual(signature, cursorSignature(key, subject, state, match[1]))) return null;
  try {
    const parsed = cursorRow.safeParse(JSON.parse(Buffer.from(match[1], "base64url").toString("utf8")));
    return parsed.success ? parsed.data : null;
  } catch {
    return null;
  }
}

export function enquiryEtag(entry: EnquiryRow) {
  return `"enquiry_${entry.id}_${entry.version}"`;
}

export function enquiryVersion(etag: string, id: string) {
  const prefix = `"enquiry_${id}_`;
  const encoded = etag.startsWith(prefix) ? etag.slice(prefix.length, -1) : "";
  const version = /^[1-9]\d{0,9}$/.test(encoded) ? Number(encoded) : 0;
  return Number.isInteger(version) && version >= 1 && version <= 2147483647 ? version : 0;
}

export function enquiryProjection(entry: EnquiryRow) {
  return { id: entry.id, name: entry.name, email: entry.email, message: entry.message,
    receivedAt: entry.receivedAt, state: entry.state, enrolmentId: entry.enrolmentId };
}

export async function listEnquiries(founder: Founder, query: NonNullable<ReturnType<typeof parseInboxQuery>>) {
  const key = workflowKey();
  if (!key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const before = query.cursor ? decodeCursor(query.cursor, key, founder.userId, query.state) : null;
  if (query.cursor && !before) return { problem: "INVALID_REQUEST" } as const;

  const { data, error, status } = await founder.client.rpc("list_tc27_enquiries", {
    p_state: query.state ?? null, p_limit: query.limit + 1, p_before: before?.[0] ?? null, p_before_id: before?.[1] ?? null,
  });
  if (error) return providerProblem(error, status);
  const rows = z.array(enquiryRow).max(51).safeParse(data);
  if (!rows.success) return { problem: "INTERNAL_ERROR" } as const;

  const items = rows.data.slice(0, query.limit).map(enquiryProjection);
  const last = items.at(-1);
  let nextCursor: string | null = null;
  if (last && rows.data.length > items.length) {
    const payload = Buffer.from(JSON.stringify([last.receivedAt, last.id])).toString("base64url");
    nextCursor = `${payload}.${cursorSignature(key, founder.userId, query.state, payload).toString("base64url")}`;
  }
  return { data: { items, nextCursor } };
}

export async function readEnquiry(founder: Founder, id: string) {
  const { data, error, status } = await founder.client.rpc("read_tc27_enquiry", { p_id: id });
  if (error) return providerProblem(error, status);
  if (data === null) return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const entry = enquiryRow.safeParse(data);
  return entry.success ? { data: entry.data } : { problem: "INTERNAL_ERROR" } as const;
}

export async function updateEnquiry(founder: Founder, id: string, version: number, state: "reviewed" | "closed") {
  const { data, error, status } = await founder.client.rpc("update_tc27_enquiry", { p_id: id, p_version: version, p_state: state });
  if (error) return providerProblem(error, status);
  if (data?.outcome === "missing") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  if (data?.outcome === "stale") return { problem: "STALE_RECORD" } as const;
  if (data?.outcome === "conflict") return { problem: "STATE_CONFLICT" } as const;
  const entry = enquiryRow.safeParse(data?.entry);
  return data?.outcome === "saved" && entry.success ? { data: entry.data } : { problem: "INTERNAL_ERROR" } as const;
}
