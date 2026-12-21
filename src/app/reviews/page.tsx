import type { Metadata } from "next";
import Link from "next/link";
import { listPublicMentorships, parsePublicMentorshipListQuery } from "@/lib/server/public-mentorships";
import { listPublicReviews, parsePublicReviewListQuery } from "@/lib/server/public-reviews";
import { ReviewEvidence } from "./review-evidence";
import styles from "./reviews.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "Reviews & Progress" };

type ReviewFilters = { mentorshipSlug?: string; mentorshipCursor?: string; cursor?: string };

function reviewsHref(filters: ReviewFilters = {}, section?: "mentorships" | "stories") {
  const params = new URLSearchParams();
  for (const [name, value] of Object.entries(filters)) if (value) params.set(name, value);
  return `/reviews${params.size ? `?${params}` : ""}${section ? `#${section}` : ""}`;
}

export default async function ReviewsPage({ searchParams }: PageProps<"/reviews">) {
  const incoming = await searchParams;
  const mentorshipParams = new URLSearchParams({ limit: "12" });
  const reviewParams = new URLSearchParams({ limit: "12" });
  for (const [name, destination, parameter] of [
    ["mentorshipCursor", mentorshipParams, "cursor"],
    ["mentorshipSlug", reviewParams, "mentorshipSlug"],
    ["cursor", reviewParams, "cursor"],
  ] as const) {
    const value = incoming[name];
    if (typeof value === "string") destination.set(parameter, value);
    else value?.forEach((option) => destination.append(parameter, option));
  }
  const mentorshipQuery = parsePublicMentorshipListQuery(mentorshipParams);
  const reviewQuery = parsePublicReviewListQuery(reviewParams);
  const [mentorships, reviews] = await Promise.all([
    mentorshipQuery ? listPublicMentorships(mentorshipQuery) : { problem: "INVALID_REQUEST" } as const,
    reviewQuery ? listPublicReviews(reviewQuery) : { problem: "INVALID_REQUEST" } as const,
  ]);
  const mentorshipSlug = reviewQuery?.mentorshipSlug;
  const mentorshipCursor = mentorshipQuery?.cursor;

  return (
    <main className={`container ${styles.page}`} id="main-content" tabIndex={-1}>
      <h1>Reviews &amp; Progress</h1>

      <section id="mentorships" aria-labelledby="mentorships-title">
        <h2 id="mentorships-title">Past Trade Like Sam mentorships</h2>
        {mentorships.problem === "INVALID_REQUEST" ? (
          <p>This mentorship page is unavailable. <Link href={reviewsHref({ mentorshipSlug }, "mentorships")}>First page</Link></p>
        ) : mentorships.problem ? (
          <p role="status">Mentorships are temporarily unavailable. Please try again later.</p>
        ) : (
          <>
            {mentorships.data.items.length ? (
              <ul className={styles.cards} role="list">
                {mentorships.data.items.map(({ slug, title, body }) => (
                  <li key={slug}>
                    <h3>{title}</h3>
                    <p className={styles.copy}>{body}</p>
                    <Link href={reviewsHref({ mentorshipCursor, mentorshipSlug: slug }, "stories")} prefetch={false}
                      aria-label={`Read student stories for ${title}`}>
                      Read student stories
                    </Link>
                  </li>
                ))}
              </ul>
            ) : <p>{mentorshipCursor ? "There are no more published mentorships." : "Past mentorships will appear here when they are published."}</p>}
            {(mentorshipCursor || mentorships.data.nextCursor) && (
              <nav className={styles.actions} aria-label="Mentorship pages">
                {mentorshipCursor && <Link href={reviewsHref({ mentorshipSlug }, "mentorships")} prefetch={false}>First page</Link>}
                {mentorships.data.nextCursor && (
                  <Link href={reviewsHref({ mentorshipSlug, mentorshipCursor: mentorships.data.nextCursor }, "mentorships")}
                    prefetch={false}>Next mentorships</Link>
                )}
              </nav>
            )}
          </>
        )}
      </section>

      <section id="stories" aria-labelledby="stories-title">
        <div className={styles.actions}>
          <h2 id="stories-title">Student stories</h2>
          {mentorshipSlug && <Link href={reviewsHref({ mentorshipCursor }, "stories")} prefetch={false}>All student stories</Link>}
        </div>
        {reviews.problem === "INVALID_REQUEST" ? (
          <p>This review page is unavailable. <Link href={reviewsHref({ mentorshipCursor }, "stories")}>First page</Link></p>
        ) : reviews.problem ? (
          <p role="status">Student stories are temporarily unavailable. Please try again later.</p>
        ) : (
          <>
            {reviews.data.items.length ? (
              <ul className={styles.cards} role="list">
                {reviews.data.items.map(({ id, displayName, feedback, evidence }) => (
                  <li key={id}>
                    <h3>{displayName}</h3>
                    <p className={styles.copy}>{feedback}</p>
                    {evidence.length > 0 && (
                      <div className={styles.actions}>
                        {evidence.map(({ id: evidenceId, path }, index) => (
                          <ReviewEvidence key={evidenceId} id={evidenceId} path={path} displayName={displayName}
                            position={index + 1} total={evidence.length} />
                        ))}
                      </div>
                    )}
                  </li>
                ))}
              </ul>
            ) : (
              <p>{mentorshipSlug ? "There are no published stories for this mentorship." : "Student stories will appear here when they are published."}</p>
            )}
            {(reviewQuery?.cursor || reviews.data.nextCursor) && (
              <nav className={styles.actions} aria-label="Student story pages">
                {reviewQuery?.cursor && (
                  <Link href={reviewsHref({ mentorshipCursor, mentorshipSlug }, "stories")} prefetch={false}>First page</Link>
                )}
                {reviews.data.nextCursor && (
                  <Link href={reviewsHref({ mentorshipCursor, mentorshipSlug, cursor: reviews.data.nextCursor }, "stories")}
                    prefetch={false}>Next stories</Link>
                )}
              </nav>
            )}
          </>
        )}
      </section>
    </main>
  );
}
