import type { Metadata } from "next";
import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { AccountFrame } from "@/components/account-frame";
import { lessonId, readStudentLesson, studentLessonAccess } from "@/lib/server/student-lessons";
import { LessonTime, replayLabels } from "../../lesson-display";
import styles from "../../student.module.css";

export const metadata: Metadata = { title: "Student lesson" };

export default async function StudentLessonPage({ params }: { params: Promise<{ lessonId: string }> }) {
  const caller = await studentLessonAccess();
  if (caller.problem === "SIGN_IN_REQUIRED") redirect("/sign-in");
  const id = lessonId.safeParse((await params).lessonId.toLowerCase());
  if (!id.success) notFound();
  const result = caller.problem ? caller : await readStudentLesson(caller.access, id.data);
  if (result.problem === "RESOURCE_UNAVAILABLE" || result.problem === "ACCESS_DENIED") notFound();
  if (result.problem) {
    return (
      <AccountFrame title="Student lesson">
        <p role="status">This lesson is temporarily unavailable.</p>
        <Link href="/student" prefetch={false}>Back to class schedule</Link>
      </AccountFrame>
    );
  }

  const lesson = result.data;
  return (
    <main className={`container ${styles.page}`} id="main-content" tabIndex={-1}>
      <Link className={styles.back} href="/student" prefetch={false}>Back to class schedule</Link>
      <header className={styles.pageHeader}>
        <div>
          <p className={styles.topic}>{lesson.cohortCode} · {lesson.topic}</p>
          <h1>{lesson.title}</h1>
          <p><LessonTime startsAt={lesson.startsAt} /></p>
        </div>
      </header>
      <div className={styles.lessonLayout}>
        <div className={styles.reading}>
          <section className={styles.panel} aria-labelledby="notes-title">
            <h2 id="notes-title">Lesson notes</h2>
            <p className={styles.notes}>{lesson.notes || "No notes are available for this lesson."}</p>
          </section>
          {lesson.materials.length > 0 && (
            <section className={styles.panel} aria-labelledby="materials-title">
              <h2 id="materials-title">Materials</h2>
              <ul className={styles.materials}>
                {lesson.materials.map((material, index) => (
                  <li key={`${index}-${material.url}`}><a href={material.url} rel="noreferrer">{material.label}</a></li>
                ))}
              </ul>
            </section>
          )}
        </div>
        <div className={styles.reading}>
          <section className={styles.panel} aria-labelledby="live-class-title">
            <h2 id="live-class-title">Live class</h2>
            {lesson.joinStatus === "available" ? (
              <a href={`/api/v1/student/lessons/${lesson.id}/join`} className="button button-primary" rel="noreferrer">
                Join live class
              </a>
            ) : lesson.joinStatus === "group_approval_required" ? (
              <p>Group approval is required. <Link href="/student" prefetch={false}>Check your class group status</Link>.</p>
            ) : <p>Live class link pending.</p>}
          </section>
          <section className={styles.panel} aria-labelledby="replay-title">
            <h2 id="replay-title">Class replay</h2>
            {lesson.replayStatus === "available" ? (
              <>
                <a href={`/api/v1/student/lessons/${lesson.id}/replay`} className="button button-primary" rel="noreferrer">
                  Watch Replay
                </a>
                <p>Opens in Telegram.</p>
              </>
            ) : (
              <p>{replayLabels[lesson.replayStatus]}.</p>
            )}
          </section>
        </div>
      </div>
    </main>
  );
}
