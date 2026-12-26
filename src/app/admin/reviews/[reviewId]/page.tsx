import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { adminReviewId, founderReviewAccess, readAdminReview, reviewEtag } from "@/lib/server/admin-reviews";
import { EnquiryFrame, EnquiryTime } from "../../enquiries/inbox";
import styles from "../../enquiries/inbox.module.css";
import { ReviewInvitation } from "../review-invitation";
import { ReviewModeration } from "../review-moderation";
import { relationshipLabels, reviewHref, ReviewProblem, stateLabels } from "../review-workspace";

export const metadata: Metadata = { title: "Review detail" };

export default async function ReviewPage({ params }: { params: Promise<{ reviewId: string }> }) {
  const caller = await founderReviewAccess();
  if (caller.problem) return <ReviewProblem problem={caller.problem} />;
  const id = adminReviewId.safeParse((await params).reviewId.toLowerCase());
  if (!id.success) notFound();
  const result = await readAdminReview(caller.access, id.data);
  if (result.problem === "RESOURCE_UNAVAILABLE") notFound();
  if (result.problem) return <ReviewProblem problem={result.problem} />;
  const { review, version } = result.data;
  const { eligibility, latestSubmission } = review;
  return (
    <EnquiryFrame title={latestSubmission?.displayName ?? "Review detail"} back={{ href: reviewHref(), label: "Back to reviews" }}>
      <section className={styles.panel} aria-labelledby="review-eligibility-heading">
        <h2 id="review-eligibility-heading">Contributor eligibility</h2>
        <dl className={styles.meta}>
          <div><dt>Status</dt><dd>{stateLabels[review.state]}</dd></div>
          <div><dt>Relationship</dt><dd>{relationshipLabels[eligibility.relationshipKind]}</dd></div>
          <div><dt>Verified</dt><dd><EnquiryTime value={review.verifiedAt} /></dd></div>
          <div><dt>Review ID</dt><dd>{review.id}</dd></div>
          {eligibility.mentorshipEntryId && <div><dt>Mentorship entry ID</dt><dd>{eligibility.mentorshipEntryId}</dd></div>}
          {eligibility.enrolmentId && <div><dt>Enrolment ID</dt><dd>{eligibility.enrolmentId}</dd></div>}
        </dl>
      </section>
      {(review.state === "invited" || review.state === "returned") && (
        <ReviewInvitation key={review.id} id={review.id} initialEtag={reviewEtag(version)} />
      )}
      <section className={styles.panel} aria-labelledby="review-submission-heading">
        <h2 id="review-submission-heading">Latest submission</h2>
        {latestSubmission ? (
          <>
            <p className={styles.message}>{latestSubmission.feedback}</p>
            <dl className={styles.meta}>
              <div><dt>Submitted</dt><dd><EnquiryTime value={latestSubmission.submittedAt} /></dd></div>
              <div><dt>Revision ID</dt><dd>{latestSubmission.id}</dd></div>
              {latestSubmission.consentVersion && <div><dt>Consent version</dt><dd>{latestSubmission.consentVersion}</dd></div>}
              <div><dt>Publication consent</dt><dd>{latestSubmission.consentRevokedAt
                ? <>Withdrawn <EnquiryTime value={latestSubmission.consentRevokedAt} /></>
                : latestSubmission.consentedAt ? <EnquiryTime value={latestSubmission.consentedAt} /> : "Awaiting consent"}</dd></div>
            </dl>
          </>
        ) : <p>Awaiting contributor feedback.</p>}
      </section>
      {latestSubmission && (
        <ReviewModeration key={latestSubmission.id} id={review.id} state={review.state} revisionId={latestSubmission.id}
          etag={reviewEtag(version)} displayName={latestSubmission.displayName} evidence={latestSubmission.evidence}
          hasConsent={Boolean(latestSubmission.consentVersion && latestSubmission.consentedAt && !latestSubmission.consentRevokedAt)} />
      )}
    </EnquiryFrame>
  );
}
