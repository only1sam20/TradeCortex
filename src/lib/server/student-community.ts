import "server-only";

import { z } from "zod";
import { enrolmentStates } from "@/lib/enrolments";
import { telegramInviteUrl } from "@/lib/lesson-links";
import { inboxActor } from "./enquiries";
import { studentProviderProblem, type StudentAccess } from "./student-lessons";

const cohortCode = z.string().regex(/^[A-Z0-9][A-Z0-9-]{1,23}$/);
const studentCohort = z.strictObject({
  code: cohortCode,
  name: z.string().min(1).max(160),
  timeZone: z.string().min(1).max(80),
  state: z.enum(enrolmentStates),
  telegramState: z.enum(["request_needed", "awaiting_approval", "approved", "removal_due", "removed"]),
});
const studentDashboard = z.strictObject({
  cohorts: z.array(studentCohort),
  communityInviteAvailable: z.boolean(),
});
const dashboardResult = z.strictObject({
  outcome: z.literal("ok"),
  dashboard: studentDashboard,
  joinableCohortCodes: z.array(cohortCode),
});
const communityInviteResult = z.strictObject({ outcome: z.literal("available"), location: telegramInviteUrl });
export const communityGrantInput = z.strictObject({ eligibleAt: z.iso.datetime() });
const communityEntitlement = z.strictObject({
  profileId: z.uuid(),
  eligibleAt: z.iso.datetime(),
  inviteIssuedAt: z.iso.datetime().nullable(),
});
const grantResult = z.strictObject({ outcome: z.literal("ok"), entitlement: communityEntitlement });

export type StudentCohort = z.infer<typeof studentCohort>;
export type StudentDashboard = z.infer<typeof studentDashboard>;
export type CommunityEntitlement = z.infer<typeof communityEntitlement>;
type Founder = NonNullable<Awaited<ReturnType<typeof inboxActor>>["access"]>;

export async function readStudentDashboard(student: StudentAccess) {
  const { data, error, status } = await student.client.rpc("read_tc27_student_dashboard");
  if (error) return studentProviderProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "ACCESS_DENIED" } as const;
  const parsed = dashboardResult.safeParse(data);
  return parsed.success ? { data: parsed.data.dashboard, joinableCohortCodes: parsed.data.joinableCohortCodes } as const
    : { problem: "INTERNAL_ERROR" } as const;
}

export async function issueCommunityInvite(student: StudentAccess) {
  const { data, error, status } = await student.client.rpc("issue_tc27_community_invite");
  if (error) return studentProviderProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "ACCESS_DENIED" } as const;
  if (data?.outcome === "not_ready") return { problem: "COMMUNITY_INVITE_UNAVAILABLE" } as const;
  const parsed = communityInviteResult.safeParse(data);
  return parsed.success ? { data: parsed.data.location } as const : { problem: "INTERNAL_ERROR" } as const;
}

export async function grantCommunityEntitlement(founder: Founder, profileId: string, eligibleAt: string) {
  const { data, error, status } = await founder.client.rpc("grant_tc27_community_entitlement", {
    p_profile_id: profileId, p_eligible_at: eligibleAt,
  });
  if (error) return studentProviderProblem(error, status);
  if (data?.outcome === "missing") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  if (data?.outcome === "invalid") return { problem: "VALIDATION_FAILED" } as const;
  if (data?.outcome === "conflict") return { problem: "STATE_CONFLICT" } as const;
  const parsed = grantResult.safeParse(data);
  return parsed.success ? { data: parsed.data.entitlement } as const : { problem: "INTERNAL_ERROR" } as const;
}
