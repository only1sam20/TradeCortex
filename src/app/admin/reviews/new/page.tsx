import type { Metadata } from "next";
import { founderReviewAccess } from "@/lib/server/admin-reviews";
import { EnquiryFrame } from "../../enquiries/inbox";
import { EligibilityForm } from "../eligibility-form";
import { reviewHref, ReviewProblem } from "../review-workspace";

export const metadata: Metadata = { title: "Register contributor" };

export default async function RegisterReviewPage() {
  const caller = await founderReviewAccess();
  if (caller.problem) return <ReviewProblem problem={caller.problem} />;
  return (
    <EnquiryFrame title="Register contributor" back={{ href: reviewHref(), label: "Back to reviews" }}>
      <EligibilityForm />
    </EnquiryFrame>
  );
}
