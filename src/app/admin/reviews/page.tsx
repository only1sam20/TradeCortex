import type { Metadata } from "next";
import Link from "next/link";
import { founderReviewAccess, listAdminReviews, type AdminReview } from "@/lib/server/admin-reviews";
import { EnquiryFrame, EnquiryTime } from "../enquiries/inbox";
import styles from "../enquiries/inbox.module.css";
import { relationshipLabels, reviewHref, reviewSearch, ReviewProblem, stateLabels, type SearchValues } from "./review-workspace";

export const metadata: Metadata = { title: "Reviews" };
const states = Object.keys(stateLabels) as AdminReview["state"][];

export default async function AdminReviewsPage({ searchParams }: { searchParams: Promise<SearchValues> }) {
  const caller = await founderReviewAccess();
  if (caller.problem) return <ReviewProblem problem={caller.problem} />;
  const query = reviewSearch(await searchParams);
  if (!query) return <ReviewProblem problem="INVALID_REQUEST" />;
  const result = await listAdminReviews(caller.access, query);
  if (result.problem) return <ReviewProblem problem={result.problem} />;
  const { items, nextCursor } = result.data;
  return (
    <EnquiryFrame title="Reviews" back={{ href: "/admin", label: "Admin Dashboard" }}>
      <div className={styles.actions}>
        <Link className="button button-primary" href={reviewHref(undefined, "new")} prefetch={false}>Register contributor</Link>
      </div>
      <nav className={styles.filters} aria-label="Review states">
        <Link className="button button-outline" href={reviewHref()} prefetch={false}
          aria-current={query.state === undefined ? "page" : undefined}>All</Link>
        {states.map((state) => (
          <Link className="button button-outline" key={state} href={reviewHref({ state })} prefetch={false}
            aria-current={query.state === state ? "page" : undefined}>{stateLabels[state]}</Link>
        ))}
      </nav>
      {items.length ? (
        <ul className={styles.entries} role="list" aria-label="Review records">
          {items.map((review) => (
            <li className={styles.panel} key={review.id}>
              <div className={styles.entryTop}>
                <h2><Link href={reviewHref(undefined, review.id)} prefetch={false}>
                  {review.latestSubmission?.displayName ?? `Review ${review.id.slice(0, 8)}`}
                </Link></h2>
                <span className={styles.state}>{stateLabels[review.state]}</span>
              </div>
              <dl className={styles.meta}>
                <div><dt>Relationship</dt><dd>{relationshipLabels[review.eligibility.relationshipKind]}</dd></div>
                <div><dt>Updated</dt><dd><EnquiryTime value={review.updatedAt} /></dd></div>
              </dl>
            </li>
          ))}
        </ul>
      ) : <div className={styles.panel}><p role="status">No reviews on this page.</p></div>}
      {(query.cursor || nextCursor) && (
        <nav className={styles.pagination} aria-label="Review pages">
          {query.cursor && <Link className="button button-outline" href={reviewHref({ ...query, cursor: undefined })}
            prefetch={false}>First page</Link>}
          {nextCursor && <Link className="button button-outline" href={reviewHref({ ...query, cursor: nextCursor })}
            prefetch={false}>Next page</Link>}
        </nav>
      )}
    </EnquiryFrame>
  );
}
