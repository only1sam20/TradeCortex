import "server-only";

import { z } from "zod";
import { deliveryStates, enrolmentStates } from "@/lib/enrolments";
import { readAdminCursor, workflowKey, writeAdminCursor } from "./workflow-cursor";
import { isSameOrigin, type ProblemCode } from "./api";
import { authConfig } from "./config";
import { inboxActor } from "./enquiries";
import { createInvitation } from "./invitation-secrets";

export { inboxActor as founderAdmissionAccess } from "./enquiries";
type Founder = NonNullable<Awaited<ReturnType<typeof inboxActor>>["access"]>;
type Failure = { problem: ProblemCode };

export const enrolmentId = z.uuid();
const cohortCode = z.string().regex(/^[A-Z0-9][A-Z0-9-]{1,23}$/);
const timestamp = z.iso.datetime();
const state = z.enum(enrolmentStates);
const name = z.string().trim().min(1).refine((value) => value.isWellFormed()
  && !value.includes("\0") && Array.from(value).length <= 120);
const email = z.string().trim().toLowerCase().pipe(z.email().max(254));

export const approvalInput = z.union([
  z.strictObject({ cohortCode, enquiryId: enrolmentId }),
  z.strictObject({ cohortCode, name, email }),
]);
export const invitationAction = z.strictObject({ action: z.enum(["retry_delivery", "replace"]) });
export const enrolmentUpdateInput = z.strictObject({ state: z.enum(["active", "paused", "ended"]) });
export const membershipDecisionInput = z.strictObject({
  groupId: enrolmentId,
  state: z.enum(["approved", "removed"]),
});
export const replayEntitlementInput = z.discriminatedUnion("state", [
  z.strictObject({ state: z.enum(["pending", "revoked"]), startsAt: z.null().optional(), endsAt: z.null().optional() }),
  z.strictObject({ state: z.literal("time_limited"), startsAt: timestamp, endsAt: timestamp }),
  z.strictObject({ state: z.literal("open_ended"), startsAt: timestamp, endsAt: z.null().optional() }),
]);

const adminEnrolment = z.strictObject({
  id: enrolmentId,
  profileId: enrolmentId,
  cohortCode,
  name: z.string(),
  email: z.string(),
  state,
  replayEntitlement: replayEntitlementInput,
  invitation: z.strictObject({ generation: z.number().int().positive(), expiresAt: timestamp, state: z.enum(deliveryStates) }).nullable(),
  currentClassGroupId: enrolmentId.nullable(),
  memberships: z.array(z.strictObject({ groupId: enrolmentId,
    state: z.enum(["request_needed", "awaiting_approval", "approved", "removal_due", "removed"]), changedAt: timestamp,
  })),
});

const versionFormat = /^[A-Za-z0-9_-]{1,94}$/;
const rosterEntry = adminEnrolment.extend({ version: z.string().regex(versionFormat), cursorCreatedAt: timestamp });
export type AdminEnrolment = z.infer<typeof adminEnrolment>;
type RosterEntry = z.infer<typeof rosterEntry>;

export function enrolmentProjection(entry: RosterEntry) {
  return adminEnrolment.strip().parse(entry);
}

export function enrolmentEtag(entry: RosterEntry) {
  return `"${entry.version}"`;
}

export function readEnrolmentVersion(tag: string) {
  return /^"[A-Za-z0-9_-]{1,94}"$/.test(tag) ? tag.slice(1, -1) : null;
}

export async function enrolmentControlAccess(request: Request, requestedId: string) {
  const caller = await inboxActor();
  if (caller.problem) return { problem: caller.problem } as const;
  const config = authConfig();
  if (!config) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  if (!isSameOrigin(request, config.appOrigin)) return { problem: "ACCESS_DENIED" } as const;

  const id = enrolmentId.safeParse(requestedId.toLowerCase());
  if (!id.success) return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const tag = request.headers.get("If-Match");
  if (!tag) return { problem: "PRECONDITION_REQUIRED" } as const;
  const version = readEnrolmentVersion(tag);
  if (!version) return { problem: "INVALID_REQUEST" } as const;
  return { access: caller.access, id: id.data, version } as const;
}

const rosterQuery = z.strictObject({
  cohortCode, state: state.optional(), cursor: z.string().min(1).max(512).optional(),
  limit: z.string().regex(/^\d{1,2}$/).transform(Number).pipe(z.number().int().min(1).max(50)).optional(),
});

export function parseRosterQuery(params: URLSearchParams) {
  const values = Object.fromEntries(params);
  if ([...params].length !== Object.keys(values).length) return null;
  const parsed = rosterQuery.safeParse(values);
  return parsed.success ? { ...parsed.data, limit: parsed.data.limit ?? 20 } : null;
}

function providerProblem(error: { code: string }, status: number): Failure {
  if (status === 429) return { problem: "RATE_LIMITED" };
  if (error.code === "42501") return { problem: "ACCESS_DENIED" };
  if (status === 0 || status >= 500 || error.code === "PGRST202") return { problem: "TEMPORARILY_UNAVAILABLE" };
  return { problem: "INTERNAL_ERROR" };
}

function mutationProblem(outcome: unknown): Failure {
  switch (outcome) {
    case "missing": return { problem: "RESOURCE_UNAVAILABLE" };
    case "stale": return { problem: "STALE_RECORD" };
    case "conflict":
    case "delivery_retry_unavailable": return { problem: "STATE_CONFLICT" };
    case "invalid": return { problem: "VALIDATION_FAILED" };
    case "invitation_replacement_required": return { problem: "REPLACEMENT_REQUIRED" };
    default: return { problem: "INTERNAL_ERROR" };
  }
}

export async function approveEnrolment(founder: Founder, input: z.infer<typeof approvalInput>) {
  const invite = createInvitation();
  if (!invite) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const { data, error, status } = await founder.client.rpc("approve_tc27_enrolment", {
    p_cohort_code: input.cohortCode, p_enquiry_id: "enquiryId" in input ? input.enquiryId : null,
    p_name: "name" in input ? input.name : null, p_email: "email" in input ? input.email : null,
    p_token_digest: invite.digest, p_ciphertext: invite.ciphertext, p_key_ref: invite.keyRef, p_valid_for_seconds: invite.validity,
  });
  if (error) return providerProblem(error, status);
  if (data?.outcome !== "created" && data?.outcome !== "existing") return mutationProblem(data?.outcome);
  const entry = rosterEntry.safeParse(data.entry);
  return entry.success ? { data: entry.data, created: data.outcome === "created" } : { problem: "INTERNAL_ERROR" } as const;
}

export async function listEnrolments(founder: Founder, query: NonNullable<ReturnType<typeof parseRosterQuery>>) {
  const key = workflowKey();
  if (!key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const scope = ["enrolment-cursor", founder.userId, query.cohortCode, query.state ?? null];
  const before = query.cursor ? readAdminCursor(query.cursor, key, scope) : null;
  if (query.cursor && !before) return { problem: "INVALID_REQUEST" } as const;

  const { data, error, status } = await founder.client.rpc("list_tc27_enrolments", {
    p_cohort_code: query.cohortCode, p_state: query.state ?? null, p_limit: query.limit + 1,
    p_before: before?.[0] ?? null, p_before_id: before?.[1] ?? null,
  });
  if (error) return providerProblem(error, status);
  if (data === null) return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const result = z.array(rosterEntry).max(51).safeParse(data);
  if (!result.success) return { problem: "INTERNAL_ERROR" } as const;
  const page = result.data.slice(0, query.limit);
  const last = page.at(-1);
  const nextCursor = last && result.data.length > page.length ? writeAdminCursor([last.cursorCreatedAt, last.id], key, scope) : null;
  return { data: { items: page.map(enrolmentProjection), nextCursor } };
}

export async function readEnrolment(founder: Founder, id: string) {
  const { data, error, status } = await founder.client.rpc("read_tc27_enrolment", { p_id: id });
  if (error) return providerProblem(error, status);
  if (data === null) return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const entry = rosterEntry.safeParse(data);
  return entry.success ? { data: entry.data } : { problem: "INTERNAL_ERROR" } as const;
}

export async function recoverInvitation(founder: Founder, id: string, version: string, action: z.infer<typeof invitationAction>["action"]) {
  const invite = action === "replace" ? createInvitation() : null;
  if (action === "replace" && !invite) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const { data, error, status } = await founder.client.rpc("recover_tc27_invitation", {
    p_id: id, p_version: version, p_action: action, p_token_digest: invite?.digest ?? null,
    p_ciphertext: invite?.ciphertext ?? null, p_key_ref: invite?.keyRef ?? null, p_valid_for_seconds: invite?.validity ?? null,
  });
  if (error) return providerProblem(error, status);
  if (data?.outcome !== "queued") return mutationProblem(data?.outcome);
  const entry = rosterEntry.safeParse(data.entry);
  return entry.success ? { data: entry.data } : { problem: "INTERNAL_ERROR" } as const;
}

function updatedEnrolment(data: { outcome?: unknown; entry?: unknown } | null) {
  if (data?.outcome !== "updated") return mutationProblem(data?.outcome);
  const entry = rosterEntry.safeParse(data.entry);
  return entry.success ? { data: entry.data } : { problem: "INTERNAL_ERROR" } as const;
}

export async function updateEnrolmentState(founder: Founder, id: string, version: string,
  input: z.infer<typeof enrolmentUpdateInput>) {
  const { data, error, status } = await founder.client.rpc("update_tc27_enrolment_state", {
    p_id: id, p_version: version, p_state: input.state,
  });
  return error ? providerProblem(error, status) : updatedEnrolment(data);
}

export async function recordTelegramMembership(founder: Founder, id: string, version: string,
  input: z.infer<typeof membershipDecisionInput>) {
  const { data, error, status } = await founder.client.rpc("set_tc27_telegram_membership", {
    p_id: id, p_version: version, p_group_id: input.groupId, p_state: input.state,
  });
  return error ? providerProblem(error, status) : updatedEnrolment(data);
}

export async function setReplayEntitlement(founder: Founder, id: string, version: string,
  input: z.infer<typeof replayEntitlementInput>) {
  const { data, error, status } = await founder.client.rpc("set_tc27_replay_entitlement", {
    p_id: id, p_version: version, p_state: input.state, p_starts_at: input.startsAt ?? null, p_ends_at: input.endsAt ?? null,
  });
  return error ? providerProblem(error, status) : updatedEnrolment(data);
}
