import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { AccountFrame } from "@/components/account-frame";
import { SignOutButton } from "@/components/account-forms";
import { listStudentLessons, parseStudentLessonListQuery, studentLessonAccess } from "@/lib/server/student-lessons";
import { LessonTime, replayLabels } from "./lesson-display";
import styles from "./student.module.css";

export const metadata: Metadata = { title: "Student Portal" };

export default async function StudentPage({ searchParams }: { searchParams: Promise<{ cursor?: string | string[] }> }) {
  const caller = await studentLessonAccess();
  if (caller.problem === "SIGN_IN_REQUIRED") redirect("/sign-in");
  if (caller.problem) {
    return <AccountFrame title="Student Portal"><p role="status">Student access is temporarily unavailable.</p></AccountFrame>;
  }
  if (!caller.access.activeCohortCodes.includes("TC27")) {
    return (
      <AccountFrame title="Student Portal">
        <p>You don’t have access to TC27 with this account.</p>
        <SignOutButton />
      </AccountFrame>
    );
  }

  const { cursor } = await searchParams;
  const params = new URLSearchParams();
  if (typeof cursor === "string") params.set("cursor", cursor);
  const query = Array.isArray(cursor) ? null : parseStudentLessonListQuery("TC27", params);
  const result = query ? await listStudentLessons(caller.access, query) : { problem: "INVALID_REQUEST" as const };
  const nextCursor = result.problem ? null : result.data.nextCursor;

  return (
    <main className={`container ${styles.page}`} id="main-content" tabIndex={-1}>
      <header className={styles.pageHeader}>
        <div>
          <h1>Student Portal</h1>
          <p>Your TC27 enrolment is active.</p>
        </div>
        <SignOutButton />
      </header>
      <section className={styles.schedule} aria-labelledby="schedule-title">
        <h2 id="schedule-title">Class schedule</h2>
        {result.problem ? (
          <p role="status">{result.problem === "INVALID_REQUEST" ? "This schedule page is unavailable." : "The lesson schedule is temporarily unavailable."}</p>
        ) : result.data.items.length ? (
          <ul className={styles.lessonList} role="list">
            {result.data.items.map((lesson) => (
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
      </section>
    </main>
  );
}
