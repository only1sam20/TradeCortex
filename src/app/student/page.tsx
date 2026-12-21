import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { AccountFrame } from "@/components/account-frame";
import { SignOutButton } from "@/components/account-forms";
import { readStudentDashboard } from "@/lib/server/student-community";
import { listStudentLessons, parseStudentLessonListQuery, studentLessonAccess } from "@/lib/server/student-lessons";
import { LessonTime, replayLabels } from "./lesson-display";
import styles from "./student.module.css";

export const metadata: Metadata = { title: "Student Portal" };

const membershipLabels = {
  request_needed: "Join request needed",
  awaiting_approval: "Awaiting approval",
  approved: "Approved",
  removal_due: "Removal pending",
  removed: "Removed",
};

export default async function StudentPage({ searchParams }: { searchParams: Promise<{ cursor?: string | string[] }> }) {
  const caller = await studentLessonAccess();
  if (caller.problem === "SIGN_IN_REQUIRED") redirect("/sign-in");
  if (caller.problem) {
    return <AccountFrame title="Student Portal"><p role="status">Student access is temporarily unavailable.</p></AccountFrame>;
  }
  const overview = await readStudentDashboard(caller.access);
  const dashboard = overview.problem ? null : overview.data;
  const cohort = dashboard?.cohorts.find(({ code }) => code === "TC27");
  const hasTc27Access = dashboard ? cohort?.state === "active" : caller.access.activeCohortCodes.includes("TC27");
  const mayRequestJoin = hasTc27Access && cohort && !overview.problem && overview.joinableCohortCodes.includes(cohort.code);
  const { cursor } = await searchParams;
  const params = new URLSearchParams();
  if (typeof cursor === "string") params.set("cursor", cursor);
  const query = Array.isArray(cursor) ? null : parseStudentLessonListQuery("TC27", params);
  const schedule = hasTc27Access
    ? query ? await listStudentLessons(caller.access, query) : { problem: "INVALID_REQUEST" as const }
    : null;
  const nextCursor = schedule && !schedule.problem ? schedule.data.nextCursor : null;

  return (
    <main className={`container ${styles.page}`} id="main-content" tabIndex={-1}>
      <header className={styles.pageHeader}>
        <div>
          <h1>Student Portal</h1>
          <p>{hasTc27Access ? "Your TC27 enrolment is active." : cohort?.state === "paused"
            ? "Your TC27 enrolment is paused." : "You don’t have active access to TC27 with this account."}</p>
        </div>
        <SignOutButton />
      </header>
      {cohort && (
        <section className={styles.panel} aria-labelledby="class-group-title">
          <h2 id="class-group-title">Private class group</h2>
          <p>{membershipLabels[cohort.telegramState]}</p>
          {mayRequestJoin && (
            <form method="post" action={`/api/v1/student/cohorts/${cohort.code}/telegram/join`}>
              <button type="submit" className="button button-outline">
                {cohort.telegramState === "awaiting_approval" ? "Open Telegram join request" : "Request to join on Telegram"}
              </button>
            </form>
          )}
        </section>
      )}
      {dashboard?.communityInviteAvailable && (
        <section className={styles.panel} aria-labelledby="community-title">
          <h2 id="community-title">Lifetime community</h2>
          <form method="post" action="/api/v1/student/community/invitation">
            <button type="submit" className="button button-outline">Open community invite</button>
          </form>
        </section>
      )}
      {overview.problem && overview.problem !== "ACCESS_DENIED"
        && <p role="status">Group and community access status is temporarily unavailable.</p>}
      {schedule && <section className={styles.schedule} aria-labelledby="schedule-title">
        <h2 id="schedule-title">Class schedule</h2>
        {schedule.problem ? (
          <p role="status">{schedule.problem === "INVALID_REQUEST" ? "This schedule page is unavailable." : "The lesson schedule is temporarily unavailable."}</p>
        ) : schedule.data.items.length ? (
          <ul className={styles.lessonList} role="list">
            {schedule.data.items.map((lesson) => (
              <li className={styles.panel} key={lesson.id}>
                <p className={styles.topic}>{lesson.topic}</p>
                <h3><Link href={`/student/lessons/${lesson.id}`} prefetch={false}>{lesson.title}</Link></h3>
                <p><LessonTime startsAt={lesson.startsAt} /></p>
                <p className={styles.status}>{replayLabels[lesson.replayStatus]}</p>
              </li>
            ))}
          </ul>
        ) : (
          <p role="status">No lessons are available on this page.</p>
        )}
        {(cursor || nextCursor) && (
          <nav className={styles.pagination} aria-label="Class schedule pages">
            {cursor && <Link href="/student" className="button button-outline" prefetch={false}>First page</Link>}
            {nextCursor && (
              <Link href={`/student?cursor=${encodeURIComponent(nextCursor)}`} className="button button-outline" prefetch={false}>
                Next page
              </Link>
            )}
          </nav>
        )}
      </section>}
    </main>
  );
}
