import "server-only";

import { z } from "zod";
import { lessonMaterialUrl, liveClassUrl, privateReplayUrl } from "@/lib/lesson-links";
import type { ProblemCode } from "./api";
import { inboxActor } from "./enquiries";
import { lessonId, parseStudentLessonListQuery } from "./student-lessons";
import { readLessonCursor, workflowKey, writeLessonCursor } from "./workflow-cursor";

export { inboxActor as founderLessonAccess, lessonId };
type Founder = NonNullable<Awaited<ReturnType<typeof inboxActor>>["access"]>;
type Failure = { problem: ProblemCode };

export const lessonCohortCode = z.string().regex(/^[A-Z0-9][A-Z0-9-]{1,23}$/);
const timestamp = z.iso.datetime();
const lessonState = z.enum(["draft", "published", "withdrawn"]);
const storedText = (min: number, max: number) => z.string().min(min).max(max)
  .refine((value) => value.isWellFormed() && !value.includes("\0"));
export const lessonEditSchema = z.strictObject({
  title: storedText(1, 160).refine((value) => value.trim().length > 0),
  topic: storedText(1, 160).refine((value) => value.trim().length > 0),
  position: z.number().int().min(1).max(2147483647),
  startsAt: timestamp.nullable(),
  notes: storedText(0, 20000),
  materials: z.array(z.strictObject({
    label: storedText(1, 120).refine((value) => value.trim().length > 0),
    url: lessonMaterialUrl,
  })).max(30),
  state: lessonState,
  showInPublicSchedule: z.boolean(),
  liveDestination: z.strictObject({ groupId: z.uuid(), url: liveClassUrl }).nullable(),
});
export const replayPublicationSchema = z.strictObject({ postUrl: privateReplayUrl });
const lessonRecord = z.strictObject({
  id: lessonId,
  cohortCode: lessonCohortCode,
  lesson: lessonEditSchema,
  replay: z.strictObject({ postUrl: privateReplayUrl, publishedAt: timestamp }).nullable(),
});
const version = z.string().regex(/^[A-Za-z0-9_-]{1,94}$/);
const detailResult = z.strictObject({ outcome: z.enum(["ok", "created", "updated"]), lesson: lessonRecord, version });
const listResult = z.strictObject({
  outcome: z.literal("ok"),
  items: z.array(lessonRecord).max(50),
  nextPosition: z.number().int().min(1).max(2147483647).nullable(),
});

export type AdminLesson = z.infer<typeof lessonRecord>;
export type LessonEdit = z.infer<typeof lessonEditSchema>;
export const lessonBodyMaxBytes = 550000;

export function lessonEtag(value: string) {
  return `"${value}"`;
}

export function readLessonVersion(tag: string) {
  return /^"[A-Za-z0-9_-]{1,94}"$/.test(tag) ? tag.slice(1, -1) : null;
}

export const parseAdminLessonListQuery = parseStudentLessonListQuery;

function providerProblem(error: { code: string }, status: number): Failure {
  if (status === 429) return { problem: "RATE_LIMITED" };
  if (error.code === "42501") return { problem: "ACCESS_DENIED" };
  if (status === 0 || status >= 500 || error.code === "PGRST202") return { problem: "TEMPORARILY_UNAVAILABLE" };
  return { problem: "INTERNAL_ERROR" };
}

function lessonResult(data: unknown, outcome: "ok" | "created" | "updated", invalid: ProblemCode = "VALIDATION_FAILED") {
  const status = typeof data === "object" && data && "outcome" in data ? data.outcome : null;
  if (status === "missing" || status === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  if (status === "stale") return { problem: "STALE_RECORD" } as const;
  if (status === "conflict") return { problem: "STATE_CONFLICT" } as const;
  if (status === "invalid") return { problem: invalid } as const;
  const result = detailResult.safeParse(data);
  if (!result.success || result.data.outcome !== outcome) return { problem: "INTERNAL_ERROR" } as const;
  return { data: result.data.lesson, version: result.data.version } as const;
}

export async function listAdminLessons(founder: Founder, query: NonNullable<ReturnType<typeof parseAdminLessonListQuery>>) {
  const key = workflowKey();
  if (!key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const scope = ["admin-lessons", founder.userId, query.cohortCode];
  const position = query.cursor ? readLessonCursor(query.cursor, key, scope) : 0;
  if (position === null) return { problem: "INVALID_REQUEST" } as const;
  const { data, error, status } = await founder.client.rpc("list_tc27_admin_lessons", {
    p_cohort_code: query.cohortCode, p_after: position, p_limit: query.limit,
  });
  if (error) return providerProblem(error, status);
  if (data?.outcome === "missing" || data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  if (data?.outcome === "invalid") return { problem: "INVALID_REQUEST" } as const;
  const parsed = listResult.safeParse(data);
  if (!parsed.success) return { problem: "INTERNAL_ERROR" } as const;
  const { items, nextPosition } = parsed.data;
  const nextCursor = nextPosition === null ? null : writeLessonCursor(nextPosition, key, scope);
  return { data: { items, nextCursor } } as const;
}

export async function readAdminLesson(founder: Founder, id: string) {
  const { data, error, status } = await founder.client.rpc("read_tc27_admin_lesson", { p_lesson_id: id });
  return error ? providerProblem(error, status) : lessonResult(data, "ok");
}

export async function createAdminLesson(founder: Founder, cohort: string, lesson: LessonEdit) {
  const { data, error, status } = await founder.client.rpc("create_tc27_admin_lesson", { p_cohort_code: cohort, p_lesson: lesson });
  return error ? providerProblem(error, status) : lessonResult(data, "created");
}

export async function updateAdminLesson(founder: Founder, id: string, expected: string, lesson: LessonEdit) {
  const { data, error, status } = await founder.client.rpc("update_tc27_admin_lesson", {
    p_lesson_id: id, p_version: expected, p_lesson: lesson,
  });
  return error ? providerProblem(error, status) : lessonResult(data, "updated");
}

export async function publishLessonReplay(founder: Founder, id: string, expected: string, url: string) {
  const { data, error, status } = await founder.client.rpc("publish_tc27_lesson_replay", {
    p_lesson_id: id, p_version: expected, p_post_url: url,
  });
  return error ? providerProblem(error, status) : lessonResult(data, "updated", "INVALID_REPLAY_DESTINATION");
}

export async function withdrawLessonReplay(founder: Founder, id: string, expected: string) {
  const { data, error, status } = await founder.client.rpc("withdraw_tc27_lesson_replay", { p_lesson_id: id, p_version: expected });
  return error ? providerProblem(error, status) : lessonResult(data, "updated");
}
