import type { Metadata } from "next";
import Image from "next/image";
import { ProgrammePhases } from "@/components/programme-phases";
import { EnquiryForm } from "@/components/enquiry-form";
import { enquiriesAvailable } from "@/lib/server/enquiries";

export const metadata: Metadata = {
  title: "TC27 Mentorship",
  description: "Explore the phases of the 2027 Trade Like Sam mentorship cohort.",
};

export const dynamic = "force-dynamic";

export default function CohortProgramme() {
  const available = enquiriesAvailable();
  return (
    <main id="main-content" tabIndex={-1}>
      <section className="programme-hero">
        <div className="container hero">
          <div>
            <p className="eyebrow gold">Trade Like Sam</p>
            <h1>TC27 <span className="gold">mentorship</span></h1>
            <p className="intro">
              The 2027 cohort provides six months of teaching and guided practice with Samuel Adeyemo.
            </p>
            <div className="actions">
              <a className="button button-gold" href="#enrolment">{available ? "Enquire about TC27" : "Enrolment status"}</a>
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

      <section className="container programme-summary" aria-labelledby="programme-title">
        <h2 id="programme-title">Programme phases</h2>
        <ProgrammePhases />
      </section>

      <section className="container guide-section" id="enrolment" aria-labelledby="enrolment-title">
        <h2 id="enrolment-title">{available ? "Enquire about TC27" : "Enrolment status"}</h2>
        <p>{available ? "Enrolment is confirmed separately." : "Website enquiries are being prepared."} The start date, class schedule and fees are pending confirmation.</p>
        <p>Confirmed class times will be shown in West Africa Time (WAT).</p>
        {available && <EnquiryForm />}
      </section>
    </main>
  );
}
