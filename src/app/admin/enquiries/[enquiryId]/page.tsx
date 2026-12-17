import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { enquiryEtag, enquiryId, inboxActor, readEnquiry } from "@/lib/server/enquiries";
import { EnquiryFrame, EnquiryProblem, EnquiryTime, enquiryInboxHref, inboxSearch } from "../inbox";
import styles from "../inbox.module.css";
import { AdmissionForm } from "../../students/admission-form";
import { EnquiryActions } from "./enquiry-actions";

export const metadata: Metadata = { title: "Enquiry details" };

type Props = {
  params: Promise<{ enquiryId: string }>;
  searchParams: Promise<Record<string, string | string[] | undefined>>;
};

export default async function EnquiryDetails({ params, searchParams }: Props) {
  const caller = await inboxActor();
  if (caller.problem) return <EnquiryProblem problem={caller.problem} />;

  const id = enquiryId.safeParse((await params).enquiryId.toLowerCase());
  if (!id.success) notFound();

  const result = await readEnquiry(caller.access, id.data);
  if (result.problem) {
    if (result.problem === "RESOURCE_UNAVAILABLE") notFound();
    return <EnquiryProblem problem={result.problem} />;
  }

  const entry = result.data;
  const back = { href: enquiryInboxHref(inboxSearch(await searchParams)), label: "Back to enquiries" };
  return (
    <EnquiryFrame title={entry.name} back={back}>
      <section className={styles.panel} aria-labelledby="enquiry-message">
        <h2 id="enquiry-message">Enquiry message</h2>
        <dl className={styles.meta}>
          <div><dt>Return email</dt><dd>{entry.email}</dd></div>
          <div><dt>Received</dt><dd><EnquiryTime value={entry.receivedAt} /></dd></div>
          {entry.enrolmentId && (
            <div><dt>Enrolment</dt><dd><Link href={`/admin/students/${entry.enrolmentId}`} prefetch={false}>View student details</Link></dd></div>
          )}
        </dl>
        <p className={styles.message}>{entry.message}</p>
      </section>
      <EnquiryActions key={entry.id} id={entry.id} initialState={entry.state} initialEtag={enquiryEtag(entry)} />
      {!entry.enrolmentId && (entry.state === "new" || entry.state === "reviewed") && (
        <AdmissionForm cohortCode="TC27" enquiryId={entry.id} />
      )}
    </EnquiryFrame>
  );
}
