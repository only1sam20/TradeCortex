import type { Metadata } from "next";
import Link from "next/link";
import { founderLessonAccess, listAdminLessons } from "@/lib/server/admin-lessons";
import { LessonTime } from "../../student/lesson-display";
import { EnquiryFrame as AdminFrame } from "../enquiries/inbox";
import styles from "../enquiries/inbox.module.css";
import { lessonsHref, lessonsSearch, LessonsProblem, type SearchValues } from "./lesson-workspace";

export const metadata: Metadata = { title: "Lessons" };
const labels = { draft: "Draft", published: "Published", withdrawn: "Withdrawn" };

export default async function AdminLessonsPage({ searchParams }: { searchParams: Promise<SearchValues> }) {
  const caller = await founderLessonAccess();
  if (caller.problem) return <LessonsProblem problem={caller.problem} />;
  const query = lessonsSearch(await searchParams);
  if (!query) return <LessonsProblem problem="INVALID_REQUEST" />;
  const result = await listAdminLessons(caller.access, query);
  if (result.problem) return <LessonsProblem problem={result.problem} />;
  const { items, nextCursor } = result.data;
  return (
    <AdminFrame title={`${query.cohortCode} lessons`} back={{ href: "/admin", label: "Admin Dashboard" }}>
      <div className={styles.actions}>
        <Link className="button button-primary" href={lessonsHref({ cohortCode: query.cohortCode }, "new")} prefetch={false}>New lesson</Link>
      </div>
      {items.length ? (
        <ul className={styles.entries} role="list" aria-label={`${query.cohortCode} lessons`}>
          {items.map((record) => (
            <li className={styles.panel} key={record.id}>
              <div className={styles.entryTop}>
                <h2><Link href={lessonsHref(query, record.id)} prefetch={false}>{record.lesson.title}</Link></h2>
                <span className={styles.state}>{labels[record.lesson.state]}</span>
              </div>
              <dl className={styles.meta}>
                <div><dt>Topic</dt><dd>{record.lesson.topic}</dd></div>
                <div><dt>Class time</dt><dd><LessonTime startsAt={record.lesson.startsAt} /></dd></div>
                <div><dt>Replay</dt><dd>{record.replay ? "Published" : "Pending"}</dd></div>
              </dl>
            </li>
          ))}
        </ul>
      ) : <div className={styles.panel}><p role="status">No lessons are available on this page.</p></div>}
      {(query.cursor || nextCursor) && (
        <nav className={styles.pagination} aria-label="Lesson pages">
          {query.cursor && <Link className="button button-outline" href={lessonsHref({ ...query, cursor: undefined })} prefetch={false}>First page</Link>}
          {nextCursor && <Link className="button button-outline" href={lessonsHref({ ...query, cursor: nextCursor })} prefetch={false}>Next page</Link>}
        </nav>
      )}
    </AdminFrame>
  );
}
