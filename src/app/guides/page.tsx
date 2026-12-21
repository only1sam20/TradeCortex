import type { Metadata } from "next";
import Link from "next/link";
import { listPublicGuides, parsePublicGuideListQuery } from "@/lib/server/public-guides";
import styles from "./guides.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "Free trading guides" };

export default async function GuidesPage({ searchParams }: PageProps<"/guides">) {
  const params = new URLSearchParams();
  for (const [name, value] of Object.entries(await searchParams)) {
    const values = typeof value === "string" ? [value] : value ?? [];
    for (const option of values) params.append(name, option);
  }
  const query = parsePublicGuideListQuery(params);
  const result = query ? await listPublicGuides(query) : { problem: "INVALID_REQUEST" } as const;

  return (
    <main className={`container ${styles.page}`} id="main-content" tabIndex={-1}>
      <h1>Free trading guides</h1>
      {result.problem === "INVALID_REQUEST" ? (
        <>
          <p>This guide page is unavailable.</p>
          <Link href="/guides" prefetch={false}>Go to the first page</Link>
        </>
      ) : result.problem ? (
        <p role="status">Guides are temporarily unavailable. Please try again later.</p>
      ) : (
        <>
          {result.data.items.length ? (
            <ul className={styles.list} role="list">
              {result.data.items.map(({ slug, title }) => (
                <li key={slug}><Link href={`/guides/${slug}`} prefetch={false}>{title}</Link></li>
              ))}
            </ul>
          ) : <p>{query?.cursor ? "There are no more published guides." : "No guides have been published yet."}</p>}
          {(query?.cursor || result.data.nextCursor) && (
            <nav aria-label="Guide pages" className={styles.pagination}>
              {query?.cursor && (
                <Link href="/guides" className="button button-outline" prefetch={false}>First page</Link>
              )}
              {result.data.nextCursor && (
                <Link
                  href={{ pathname: "/guides", query: { cursor: result.data.nextCursor, limit: query?.limit } }}
                  className="button button-outline"
                  prefetch={false}
                >
                  Next page
                </Link>
              )}
            </nav>
          )}
        </>
      )}
    </main>
  );
}
