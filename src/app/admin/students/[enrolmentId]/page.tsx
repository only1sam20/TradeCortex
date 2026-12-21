import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { enrolmentLabels } from "@/lib/enrolments";
import { enrolmentEtag, enrolmentId, enrolmentProjection, founderAdmissionAccess, readEnrolment } from "@/lib/server/admissions";
import { EnquiryFrame as AdminFrame } from "../../enquiries/inbox";
import styles from "../../enquiries/inbox.module.css";
import { AdmissionsProblem, rosterHref, rosterSearch, type RosterSearchValues } from "../roster";
import { InvitationActions } from "./invitation-actions";
import { StudentAccessControls } from "./access-controls";

export const metadata: Metadata = { title: "Student details" };

type Props = {
  params: Promise<{ enrolmentId: string }>;
  searchParams: Promise<RosterSearchValues>;
};

export default async function StudentDetails({ params, searchParams }: Props) {
  const caller = await founderAdmissionAccess();
  if (caller.problem) return <AdmissionsProblem problem={caller.problem} />;

  const id = enrolmentId.safeParse((await params).enrolmentId.toLowerCase());
  if (!id.success) notFound();
  const result = await readEnrolment(caller.access, id.data);
  if (result.problem) {
    if (result.problem === "RESOURCE_UNAVAILABLE") notFound();
    return <AdmissionsProblem problem={result.problem} />;
  }

  const entry = result.data;
  const returnQuery = rosterSearch(await searchParams);
  const back = returnQuery?.cohortCode === entry.cohortCode ? rosterHref(returnQuery)
    : rosterHref({ cohortCode: entry.cohortCode, limit: 20 });
  return (
    <AdminFrame title={entry.name} back={{ href: back, label: "Back to student roster" }}>
      <section className={styles.panel} aria-labelledby="student-enrolment-heading">
        <h2 id="student-enrolment-heading">Enrolment details</h2>
        <dl className={styles.meta}>
          <div><dt>Cohort</dt><dd>{entry.cohortCode}</dd></div>
          <div><dt>Email</dt><dd>{entry.email}</dd></div>
          <div><dt>Enrolment status</dt><dd>{enrolmentLabels[entry.state]}</dd></div>
        </dl>
      </section>
      <InvitationActions key={enrolmentEtag(entry)} id={entry.id} eligible={entry.state === "invited"}
        initialInvitation={entry.invitation} initialEtag={enrolmentEtag(entry)} />
      <StudentAccessControls initial={enrolmentProjection(entry)} initialTag={enrolmentEtag(entry)} />
    </AdminFrame>
  );
}
