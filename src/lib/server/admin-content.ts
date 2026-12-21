import "server-only";

import { z } from "zod";
import { contentSlug } from "@/lib/content-slug";
import { guideVideoUrl } from "@/lib/guide-links";
import { apiHandler, isSameOrigin, readJson, type ProblemCode } from "./api";
import { authConfig } from "./config";
import { inboxActor } from "./enquiries";
import { readContentCursor, workflowKey, writeContentCursor } from "./workflow-cursor";

export { inboxActor as founderContentAccess };
type Founder = NonNullable<Awaited<ReturnType<typeof inboxActor>>["access"]>;
type Failure = { problem: ProblemCode };

export const contentId = z.uuid();
const kind = z.enum(["home", "founder", "guide", "mentorship", "cohort"]);
const cohortCode = z.string().regex(/^[A-Z0-9][A-Z0-9-]{1,23}(?![\s\S])/);
const timestamp = z.iso.datetime();
const version = z.string().regex(/^[A-Za-z0-9_-]{1,94}$/);
const storedText = (min: number, max: number) => z.string().min(min)
  .refine((value) => value.isWellFormed() && !value.includes("\0") && Array.from(value).length <= max);

export const contentDraftSchema = z.strictObject({
  title: storedText(1, 160).refine((value) => value.trim().length > 0),
  body: storedText(0, 20000),
  youtubeVideoId: z.string().length(11).regex(/^[A-Za-z0-9_-]{11}$/).nullish(),
  youtubeUrl: guideVideoUrl.nullish(),
  photoAssetRef: storedText(1, 400).refine((value) => value.trim().length > 0).nullish(),
  enquiryPath: z.string().max(512).regex(/^\/(?!\/)[^\\\r\n]*$/)
    .refine((value) => value.isWellFormed() && !Array.from(value).some((character) => character.charCodeAt(0) < 32))
    .nullish(),
});

const attributes = {
  home: "youtubeVideoId",
  founder: "photoAssetRef",
  guide: "youtubeUrl",
  mentorship: null,
  cohort: "enquiryPath",
} as const;

export const contentCreateSchema = z.strictObject({
  kind,
  slug: contentSlug,
  cohortCode: cohortCode.optional(),
  draft: contentDraftSchema,
}).refine((input) => (input.kind === "cohort") === (input.cohortCode !== undefined))
  .refine((input) => input.kind !== "home" && input.kind !== "founder" || input.slug === input.kind)
  .refine((input) => Object.values(attributes).every((key) =>
    key === null || key === attributes[input.kind] || input.draft[key] == null));

const phaseDates = z.strictObject({
  phase: z.enum(["teaching", "guidance"]),
  startsOn: z.iso.date().nullable(),
  endsOn: z.iso.date().nullable(),
}).refine(({ startsOn, endsOn }) => startsOn === null || endsOn === null || startsOn <= endsOn);

export const contentPublicationSchema = z.strictObject({
  revisionId: contentId,
  phaseDates: z.array(phaseDates).max(2)
    .refine((dates) => new Set(dates.map(({ phase }) => phase)).size === dates.length).optional(),
});

const revision = z.strictObject({ id: contentId, createdAt: timestamp, content: contentDraftSchema });
const entry = z.strictObject({
  id: contentId,
  kind,
  slug: contentSlug,
  cohortCode: cohortCode.nullable(),
  draft: revision.nullable(),
  published: revision.nullable(),
  publishedAt: timestamp.nullable(),
});
const detailResult = z.strictObject({ outcome: z.enum(["ok", "created", "updated"]), entry, version });
const listResult = z.strictObject({
  outcome: z.literal("ok"),
  items: z.array(entry).max(50),
  nextId: contentId.nullable(),
});
const listQuery = z.strictObject({
  kind: kind.optional(),
  cursor: z.string().min(1).max(512).optional(),
  limit: z.string().regex(/^\d{1,2}$/).transform(Number).pipe(z.number().int().min(1).max(50)).optional(),
});

export type AdminContent = z.infer<typeof entry>;
export type ContentKind = z.infer<typeof kind>;
export type ContentDraft = z.infer<typeof contentDraftSchema>;
export type ContentCreate = z.infer<typeof contentCreateSchema>;
export type ContentPublication = z.infer<typeof contentPublicationSchema>;
export type ContentQuery = { kind?: ContentKind; cursor?: string; limit: number };
export const contentBodyMaxBytes = 300000;

export function contentEtag(value: string) {
  return `"${value}"`;
}

export function readContentVersion(tag: string) {
  return /^"[A-Za-z0-9_-]{1,94}"$/.test(tag) ? tag.slice(1, -1) : null;
}

export function parseContentQuery(params: URLSearchParams): ContentQuery | null {
  const values = Object.fromEntries(params);
  if ([...params].length !== Object.keys(values).length) return null;
  const result = listQuery.safeParse(values);
  return result.success ? { ...result.data, limit: result.data.limit ?? 20 } : null;
}

function providerProblem(error: { code: string }, status: number): Failure {
  if (status === 429) return { problem: "RATE_LIMITED" };
  if (error.code === "42501") return { problem: "ACCESS_DENIED" };
  if (status === 0 || status >= 500 || error.code === "PGRST202") return { problem: "TEMPORARILY_UNAVAILABLE" };
  return { problem: "INTERNAL_ERROR" };
}

function contentResult(data: unknown, outcome: "ok" | "created" | "updated") {
  const status = typeof data === "object" && data && "outcome" in data ? data.outcome : null;
  if (status === "missing") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  if (status === "stale") return { problem: "STALE_RECORD" } as const;
  if (status === "conflict") return { problem: "STATE_CONFLICT" } as const;
  if (status === "invalid") return { problem: "VALIDATION_FAILED" } as const;
  const parsed = detailResult.safeParse(data);
  if (!parsed.success || parsed.data.outcome !== outcome) return { problem: "INTERNAL_ERROR" } as const;
  return { data: parsed.data.entry, version: parsed.data.version } as const;
}

export async function listAdminContent(founder: Founder, query: ContentQuery) {
  const key = workflowKey();
  if (!key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const scope = ["admin-content", founder.userId, query.kind ?? null];
  const cursor = query.cursor ? readContentCursor(query.cursor, key, scope) : null;
  if (query.cursor && cursor === null) return { problem: "INVALID_REQUEST" } as const;
  const { data, error, status } = await founder.client.rpc("list_tc_admin_content", {
    p_kind: query.kind ?? null, p_after_id: cursor, p_limit: query.limit,
  });
  if (error) return providerProblem(error, status);
  if (data?.outcome === "invalid") return { problem: "INVALID_REQUEST" } as const;
  const parsed = listResult.safeParse(data);
  if (!parsed.success) return { problem: "INTERNAL_ERROR" } as const;
  const { items, nextId } = parsed.data;
  const nextCursor = nextId ? writeContentCursor(nextId, key, scope) : null;
  return { data: { items, nextCursor } } as const;
}

export async function readAdminContent(founder: Founder, id: string) {
  const { data, error, status } = await founder.client.rpc("read_tc_admin_content", { p_entry_id: id });
  return error ? providerProblem(error, status) : contentResult(data, "ok");
}

export async function createAdminContent(founder: Founder, input: ContentCreate) {
  const { data, error, status } = await founder.client.rpc("create_tc_admin_content", {
    p_kind: input.kind, p_slug: input.slug, p_cohort_code: input.cohortCode ?? null, p_draft: input.draft,
  });
  return error ? providerProblem(error, status) : contentResult(data, "created");
}

export async function saveAdminContentDraft(founder: Founder, id: string, expected: string, draft: ContentDraft) {
  const { data, error, status } = await founder.client.rpc("save_tc_content_draft", {
    p_entry_id: id, p_version: expected, p_draft: draft,
  });
  return error ? providerProblem(error, status) : contentResult(data, "updated");
}

export async function publishAdminContent(founder: Founder, id: string, expected: string, input: ContentPublication) {
  const { data, error, status } = await founder.client.rpc("publish_tc_content", {
    p_entry_id: id, p_version: expected, p_revision_id: input.revisionId, p_phase_dates: input.phaseDates ?? null,
  });
  return error ? providerProblem(error, status) : contentResult(data, "updated");
}

export function adminContentMutation<Schema extends z.ZodType>(
  schema: Schema,
  mutate: (founder: Founder, id: string, expected: string, input: z.output<Schema>) =>
    Promise<ReturnType<typeof contentResult> | Failure>,
  maxBytes?: number,
) {
  return apiHandler(async (response, request: Request, context: { params: Promise<{ entryId: string }> }) => {
    const caller = await inboxActor();
    if (caller.problem) return response.problem(caller.problem);
    const config = authConfig();
    if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
    if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");
    const id = contentId.safeParse((await context.params).entryId.toLowerCase());
    if (!id.success) return response.problem("RESOURCE_UNAVAILABLE");
    const tag = request.headers.get("If-Match");
    if (tag === null) return response.problem("PRECONDITION_REQUIRED");
    const expected = readContentVersion(tag);
    if (!expected) return response.problem("INVALID_REQUEST");
    const input = await readJson(request, schema, maxBytes);
    if (input.problem) return response.problem(input.problem);
    const result = await mutate(caller.access, id.data, expected, input.data);
    return result.problem ? response.problem(result.problem) : response.json(result.data, 200, { ETag: contentEtag(result.version) });
  });
}
