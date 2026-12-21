import "server-only";

import { z } from "zod";
import { liveClassUrl, telegramInviteUrl } from "@/lib/lesson-links";
import { studentProviderProblem, type StudentAccess } from "./student-lessons";

const joinDestination = z.strictObject({ outcome: z.literal("available"), location: telegramInviteUrl });
const liveDestination = z.strictObject({ outcome: z.literal("available"), location: liveClassUrl });

export async function requestStudentClassJoin(student: StudentAccess, cohortCode: string) {
  const { data, error, status } = await student.client.rpc("request_tc_student_class_join", { p_cohort_code: cohortCode });
  if (error) return studentProviderProblem(error, status);
  switch (data?.outcome) {
    case "unavailable": return { problem: "RESOURCE_UNAVAILABLE" } as const;
    case "pending": return { problem: "GROUP_INVITE_UNAVAILABLE" } as const;
    case "already_approved": return { problem: "STATE_CONFLICT" } as const;
  }
  const result = joinDestination.safeParse(data);
  return result.success ? { data: result.data.location } as const : { problem: "INTERNAL_ERROR" } as const;
}

export async function openStudentLiveLesson(student: StudentAccess, id: string) {
  const { data, error, status } = await student.client.rpc("open_tc_student_live_lesson", { p_lesson_id: id });
  if (error) return studentProviderProblem(error, status);
  switch (data?.outcome) {
    case "unavailable": return { problem: "RESOURCE_UNAVAILABLE" } as const;
    case "pending": return { problem: "LIVE_LINK_PENDING" } as const;
    case "group_approval_required": return { problem: "GROUP_APPROVAL_REQUIRED" } as const;
  }
  const result = liveDestination.safeParse(data);
  return result.success ? { data: result.data.location } as const : { problem: "INTERNAL_ERROR" } as const;
}
