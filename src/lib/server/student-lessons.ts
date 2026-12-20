import "server-only";

import { z } from "zod";
import type { ProblemCode } from "./api";
import { requestAccess } from "./auth";
import { readLessonCursor, workflowKey, writeLessonCursor } from "./workflow-cursor";

type StudentAccess = Extract<Awaited<ReturnType<typeof requestAccess>>, { kind: "account" }>;
type Failure = { problem: ProblemCode };

const cohortCode = z.string().regex(/^[A-Z0-9][A-Z0-9-]{1,23}$/);
export const lessonId = z.uuid();
const replayStatus = z.enum(["pending", "available", "group_approval_required", "outside_access_period"]);
const lessonCard = z.strictObject({
  id: lessonId,
  title: z.string().min(1).max(160),
  topic: z.string().min(1).max(160),
  startsAt: z.iso.datetime().nullable(),
  replayStatus,
});
const materialUrl = z.string().max(2048).refine((value) => {
  if (!value.startsWith("https://") || /[\s\\]/.test(value)) return false;
  const url = URL.parse(value);
  return !!url && url.protocol === "https:" && !url.username && !url.password;
});
const studentLesson = lessonCard.extend({
  cohortCode,
  timeZone: z.string().min(1).max(80),
  notes: z.string().max(20000),
  materials: z.array(z.strictObject({ label: z.string().min(1).max(120), url: materialUrl })).max(30),
  joinStatus: z.enum(["available", "group_approval_required", "pending"]),
});
const listResult = z.strictObject({
  outcome: z.literal("ok"),
  items: z.array(lessonCard).max(50),
  nextPosition: z.number().int().min(1).max(2147483647).nullable(),
});
const detailResult = z.strictObject({ outcome: z.literal("ok"), lesson: studentLesson });
const replayResult = z.strictObject({
  outcome: z.literal("available"),
  location: z.string().max(2048)
    .regex(/^https:\/\/t\.me\/c\/[1-9][0-9]*\/[1-9][0-9]*(?:\/[1-9][0-9]*)?$/)
    .refine((value) => URL.parse(value)?.href === value),
});
const listQuery = z.strictObject({
  cursor: z.string().min(1).max(512).optional(),
  limit: z.string().regex(/^\d{1,2}$/).transform(Number).pipe(z.number().int().min(1).max(50)).optional(),
});

export type LessonReplayStatus = z.infer<typeof replayStatus>;

export async function studentLessonAccess() {
  const access = await requestAccess();
  if (access.kind === "visitor") return { problem: "SIGN_IN_REQUIRED" } as const;
  if (access.kind === "rate-limited") return { problem: "RATE_LIMITED" } as const;
  if (access.kind !== "account") return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  return { access } as const;
}

export function parseStudentLessonListQuery(code: string, params: URLSearchParams) {
  const cohort = cohortCode.safeParse(code);
  if (!cohort.success || new Set(params.keys()).size !== params.size) return null;
  const options = listQuery.safeParse(Object.fromEntries(params));
  if (!options.success) return null;
  return { cohortCode: cohort.data, cursor: options.data.cursor, limit: options.data.limit ?? 20 };
}

function providerProblem(error: { code: string }, status: number): Failure {
  if (status === 429) return { problem: "RATE_LIMITED" };
  if (error.code === "42501") return { problem: "ACCESS_DENIED" };
  if (status === 0 || status >= 500 || error.code === "PGRST202") return { problem: "TEMPORARILY_UNAVAILABLE" };
  return { problem: "INTERNAL_ERROR" };
}

export async function listStudentLessons(student: StudentAccess, query: NonNullable<ReturnType<typeof parseStudentLessonListQuery>>) {
  const key = workflowKey();
  if (!key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const scope = ["student-lessons", student.userId, query.cohortCode];
  const position = query.cursor ? readLessonCursor(query.cursor, key, scope) : 0;
  if (position === null) return { problem: "INVALID_REQUEST" } as const;
  const { data, error, status } = await student.client.rpc("list_tc_student_lessons", {
    p_cohort_code: query.cohortCode, p_after: position, p_limit: query.limit,
  });
  if (error) return providerProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  if (data?.outcome === "invalid") return { problem: "INVALID_REQUEST" } as const;
  const result = listResult.safeParse(data);
  if (!result.success) return { problem: "INTERNAL_ERROR" } as const;
  const { items, nextPosition } = result.data;
  const nextCursor = nextPosition === null ? null : writeLessonCursor(nextPosition, key, scope);
  return { data: { items, nextCursor } } as const;
}

export async function readStudentLesson(student: StudentAccess, id: string) {
  const { data, error, status } = await student.client.rpc("read_tc_student_lesson", { p_lesson_id: id });
  if (error) return providerProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const result = detailResult.safeParse(data);
  return result.success ? { data: result.data.lesson } as const : { problem: "INTERNAL_ERROR" } as const;
}

export async function openStudentReplay(student: StudentAccess, id: string) {
  const { data, error, status } = await student.client.rpc("open_tc_student_replay", { p_lesson_id: id });
  if (error) return providerProblem(error, status);
  switch (data?.outcome) {
    case "unavailable": return { problem: "RESOURCE_UNAVAILABLE" } as const;
    case "pending": return { problem: "REPLAY_PENDING" } as const;
    case "group_approval_required": return { problem: "GROUP_APPROVAL_REQUIRED" } as const;
    case "outside_access_period": return { problem: "REPLAY_OUTSIDE_ACCESS_PERIOD" } as const;
  }
  const result = replayResult.safeParse(data);
  return result.success ? { data: result.data.location } as const : { problem: "INTERNAL_ERROR" } as const;
}
