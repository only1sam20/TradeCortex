import type { LessonReplayStatus } from "@/lib/server/student-lessons";

const wat = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Africa/Lagos",
  dateStyle: "medium",
  timeStyle: "short",
});

export const replayLabels: Record<LessonReplayStatus, string> = {
  pending: "Replay pending",
  available: "Replay available",
  group_approval_required: "Group approval required",
  outside_access_period: "Replay is outside your access period",
};

export function LessonTime({ startsAt }: { startsAt: string | null }) {
  if (!startsAt) return <>Class time pending</>;
  return <time dateTime={startsAt}>{wat.format(new Date(startsAt))} WAT</time>;
}
