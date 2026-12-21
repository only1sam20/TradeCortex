import type { Metadata } from "next";
import Image from "next/image";
import { ProgrammePhases } from "@/components/programme-phases";
import { EnquiryForm } from "@/components/enquiry-form";
import { enquiriesAvailable } from "@/lib/server/enquiries";
import { readPublicProgramme } from "@/lib/server/public-programme";
import { LessonTime } from "../student/lesson-display";
import styles from "./programme.module.css";

export const metadata: Metadata = {
  title: "TC27 Mentorship",
  description: "Explore the phases of the 2027 Trade Like Sam mentorship cohort.",
};

export const dynamic = "force-dynamic";

export default async function CohortProgramme() {
  const available = enquiriesAvailable();
  const result = await readPublicProgramme("TC27");
  const programme = result.data;
  const path = programme?.enquiryPath;
  const alternatePath = path === "/tc27" || path === "/tc27#enrolment" ? null : path;
  const enquiryTitle = available || alternatePath ? "Enquire about TC27" : "Enrolment status";
  const schedule = programme?.schedule ?? [];

  return (
    <main id="main-content" tabIndex={-1}>
      <section className="programme-hero">
        <div className="container hero">
          <div>
            <p className="eyebrow gold">Trade Like Sam</p>
            {programme ? <h1 className={`gold ${styles.title}`}>{programme.title}</h1> : (
              <>
                <h1>TC27 <span className="gold">mentorship</span></h1>
                <p className="intro">
                  The 2027 cohort provides six months of teaching and guided practice with Samuel Adeyemo.
                </p>
              </>
            )}
            <div className="actions">
              <a className="button button-gold" href="#enrolment">{enquiryTitle}</a>
            </div>
          </div>
          <div className="cohort-art" aria-hidden="true">
            <Image
              src="/brand/tc27-logo.webp"
              alt=""
              width={924}
              height={384}
              unoptimized
              preload
            />
          </div>
        </div>
      </section>

      {programme && (
        <div className={`container ${styles.overview}`}>
          <div className={styles.body}>{programme.body}</div>
        </div>
      )}

      <section className="container programme-summary" aria-labelledby="programme-title">
        <h2 id="programme-title">Programme phases</h2>
        <ProgrammePhases phaseDates={programme?.phases ?? []} />
      </section>

      <section className={`container ${styles.schedule}`} aria-labelledby="schedule-title">
        <h2 id="schedule-title">Class schedule</h2>
        {schedule.length > 0 ? (
          <>
            <p>Class times are shown in West Africa Time (WAT).</p>
            <ul className={styles.lessons} role="list">
              {schedule.map(({ title, topic, startsAt }, position) => (
                <li key={position}>
                  <div>
                    <h3>{title}</h3>
                    <p>{topic}</p>
                  </div>
                  <p>{startsAt ? <LessonTime startsAt={startsAt} /> : "Time to be announced"}</p>
                </li>
              ))}
            </ul>
          </>
        ) : (
          <p>{result.problem && result.problem !== "RESOURCE_UNAVAILABLE"
            ? "The class schedule is temporarily unavailable."
            : "The class schedule is pending confirmation."}</p>
        )}
      </section>

      <section className="container guide-section" id="enrolment" aria-labelledby="enrolment-title">
        <h2 id="enrolment-title">{enquiryTitle}</h2>
        {available && <p>Enrolment is confirmed separately.</p>}
        {!available && !alternatePath && <p>Website enquiries are being prepared.</p>}
        {!programme && <p>Fees are pending confirmation.</p>}
        {available && <EnquiryForm />}
        {alternatePath && <p><a href={alternatePath}>Open the enquiry page</a></p>}
      </section>
    </main>
  );
}
