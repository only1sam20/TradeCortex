import type { Metadata } from "next";
import Link from "next/link";
import { deliveryLabels, enrolmentLabels, enrolmentStates } from "@/lib/enrolments";
import { founderAdmissionAccess, listEnrolments } from "@/lib/server/admissions";
import { EnquiryFrame as AdminFrame } from "../enquiries/inbox";
import styles from "../enquiries/inbox.module.css";
import { AdmissionForm } from "./admission-form";
import { AdmissionsProblem, rosterHref, rosterSearch, type RosterSearchValues } from "./roster";

export const metadata: Metadata = { title: "Student roster" };

export default async function StudentRoster({ searchParams }: { searchParams: Promise<RosterSearchValues> }) {
  const caller = await founderAdmissionAccess();
  if (caller.problem) return <AdmissionsProblem problem={caller.problem} />;

  const query = rosterSearch(await searchParams);
  if (!query) return <AdmissionsProblem problem="INVALID_REQUEST" />;
  const result = await listEnrolments(caller.access, query);
  if (result.problem) return <AdmissionsProblem problem={result.problem} />;

  return (
    <AdminFrame title={`${query.cohortCode} student roster`} back={{ href: "/admin", label: "Admin Dashboard" }}>
      <nav aria-label="Filter students by enrolment status">
        <ul className={styles.filters}>
          {([undefined, ...enrolmentStates] as const).map((state) => (
            <li key={state ?? "all"}>
              <Link className="button button-outline" href={rosterHref({ ...query, state, cursor: undefined })}
                aria-current={state === query.state ? "page" : undefined} prefetch={false}>
                {state ? enrolmentLabels[state] : "All"}
              </Link>
            </li>
          ))}
        </ul>
      </nav>

      {result.data.items.length ? (
        <ul className={styles.entries} role="list" aria-label={`${query.cohortCode} students`}>
          {result.data.items.map((entry) => (
            <li className={styles.panel} key={entry.id}>
              <div className={styles.entryTop}>
                <h2><Link href={rosterHref(query, entry.id)} prefetch={false}>{entry.name}</Link></h2>
                <span className={styles.state}>{enrolmentLabels[entry.state]}</span>
              </div>
              <dl className={styles.meta}>
                <div><dt>Email</dt><dd>{entry.email}</dd></div>
                <div><dt>Invitation delivery</dt><dd>{entry.invitation ? deliveryLabels[entry.invitation.state] : "No invitation"}</dd></div>
              </dl>
            </li>
          ))}
        </ul>
      ) : (
        <div className={styles.panel}><p role="status">No students match this filter.</p></div>
      )}

      {(query.cursor || result.data.nextCursor) && (
        <nav className={styles.pagination} aria-label="Student roster pages">
          {query.cursor && (
            <Link className="button button-outline" href={rosterHref({ ...query, cursor: undefined })} prefetch={false}>First page</Link>
          )}
          {result.data.nextCursor && (
            <Link className="button button-outline" href={rosterHref({ ...query, cursor: result.data.nextCursor })} prefetch={false}>Next page</Link>
          )}
        </nav>
      )}

      <AdmissionForm cohortCode={query.cohortCode} />
    </AdminFrame>
  );
}
