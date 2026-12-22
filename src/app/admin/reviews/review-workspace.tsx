import Link from "next/link";
import { redirect } from "next/navigation";
import { parseReviewQuery, type AdminReview, type ReviewQuery } from "@/lib/server/admin-reviews";
import type { ProblemCode } from "@/lib/server/api";
import { EnquiryFrame } from "../enquiries/inbox";
import styles from "../enquiries/inbox.module.css";

const root = "/admin/reviews";
export type SearchValues = Record<string, string | string[] | undefined>;

export const relationshipLabels = {
  prior_mentorship: "Prior mentorship",
  personal_guidance: "Personal guidance",
} as const;

export const stateLabels: Record<AdminReview["state"], string> = {
  invited: "Awaiting submission",
  pending: "Pending review",
  returned: "Returned for edits",
  published: "Published",
  withdrawn: "Withdrawn",
};

export function reviewSearch(values: SearchValues) {
  const params = new URLSearchParams();
  for (const [name, value] of Object.entries(values)) {
    if (typeof value === "string") params.append(name, value);
    else value?.forEach((part) => params.append(name, part));
  }
  return parseReviewQuery(params);
}

export function reviewHref(query?: Partial<ReviewQuery>, id?: string) {
  const params = new URLSearchParams();
  if (query?.state) params.set("state", query.state);
  if (query?.cursor) params.set("cursor", query.cursor);
  if (query?.limit && query.limit !== 20) params.set("limit", String(query.limit));
  return `${id ? `${root}/${encodeURIComponent(id)}` : root}${params.size ? `?${params}` : ""}`;
}

export function ReviewProblem({ problem }: { problem: ProblemCode }) {
  if (problem === "SIGN_IN_REQUIRED") redirect("/sign-in");
  const message = problem === "ACCESS_DENIED"
    ? "Open the Admin Dashboard to verify your founder access."
    : problem === "INVALID_REQUEST"
      ? "This review list link is unavailable."
      : problem === "RATE_LIMITED"
        ? "Too many requests. Try again shortly."
        : "Reviews are temporarily unavailable. Try again shortly.";
  return (
    <EnquiryFrame title="Reviews" back={{ href: "/admin", label: "Admin Dashboard" }}>
      <div className={styles.panel}>
        <p role="status">{message}</p>
        {problem === "INVALID_REQUEST" && <Link href={root} prefetch={false}>Open the review list</Link>}
      </div>
    </EnquiryFrame>
  );
}
