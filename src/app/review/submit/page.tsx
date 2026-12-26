import type { Metadata } from "next";
import { AccountFrame } from "@/components/account-frame";
import { reviewConsentNotice } from "@/lib/server/review-invite";
import { reviewEvidenceBrowserConfig } from "@/lib/server/review-evidence-config";
import { ReviewForm } from "./review-form";

export const metadata: Metadata = { title: "Share your experience", robots: { index: false, follow: false } };
export const dynamic = "force-dynamic";

export default function ReviewSubmissionPage() {
  return (
    <AccountFrame title="Share your experience">
      <ReviewForm notice={reviewConsentNotice()} storage={reviewEvidenceBrowserConfig()} />
    </AccountFrame>
  );
}
