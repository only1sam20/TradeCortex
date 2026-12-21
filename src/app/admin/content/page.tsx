import type { Metadata } from "next";
import Link from "next/link";
import { founderContentAccess, listAdminContent, type AdminContent } from "@/lib/server/admin-content";
import { EnquiryFrame, EnquiryTime } from "../enquiries/inbox";
import styles from "../enquiries/inbox.module.css";
import { contentKinds, contentLabels } from "./content-kinds";
import { contentHref, contentSearch, ContentProblem, type SearchValues } from "./content-workspace";

export const metadata: Metadata = { title: "Content" };

function publicationState(entry: AdminContent) {
  if (!entry.published) return "Draft";
  if (entry.draft && entry.draft.id !== entry.published.id) return "Published · Draft changes";
  return "Published";
}

export default async function AdminContentPage({ searchParams }: { searchParams: Promise<SearchValues> }) {
  const caller = await founderContentAccess();
  if (caller.problem) return <ContentProblem problem={caller.problem} />;
  const query = contentSearch(await searchParams);
  if (!query) return <ContentProblem problem="INVALID_REQUEST" />;
  const result = await listAdminContent(caller.access, query);
  if (result.problem) return <ContentProblem problem={result.problem} />;
  const { items, nextCursor } = result.data;
  return (
    <EnquiryFrame title="Content" back={{ href: "/admin", label: "Admin Dashboard" }}>
      <nav className={styles.filters} aria-label="Content kinds">
        <Link className="button button-outline" href={contentHref()} prefetch={false}
          aria-current={query.kind === undefined ? "page" : undefined}>All</Link>
        {contentKinds.map((kind) => (
          <Link key={kind} className="button button-outline" href={contentHref({ kind })} prefetch={false}
            aria-current={query.kind === kind ? "page" : undefined}>{contentLabels[kind]}</Link>
        ))}
      </nav>
      <div className={styles.actions}>
        <Link className="button button-primary" href={contentHref({ kind: query.kind }, "new")} prefetch={false}>New content</Link>
      </div>
      {items.length ? (
        <ul className={styles.entries} role="list" aria-label="Content entries">
          {items.map((entry) => (
            <li className={styles.panel} key={entry.id}>
              <div className={styles.entryTop}>
                <h2><Link href={contentHref(undefined, entry.id)} prefetch={false}>
                  {entry.draft?.content.title ?? entry.published?.content.title ?? entry.slug}
                </Link></h2>
                <span className={styles.state}>{publicationState(entry)}</span>
              </div>
              <dl className={styles.meta}>
                <div><dt>Kind</dt><dd>{contentLabels[entry.kind]}</dd></div>
                <div><dt>Slug</dt><dd>{entry.slug}</dd></div>
                {entry.cohortCode && <div><dt>Cohort</dt><dd>{entry.cohortCode}</dd></div>}
                {entry.publishedAt && <div><dt>Published</dt><dd><EnquiryTime value={entry.publishedAt} /></dd></div>}
              </dl>
            </li>
          ))}
        </ul>
      ) : <div className={styles.panel}><p role="status">No content entries on this page.</p></div>}
      {(query.cursor || nextCursor) && (
        <nav className={styles.pagination} aria-label="Content pages">
          {query.cursor && <Link className="button button-outline" href={contentHref({ ...query, cursor: undefined })}
            prefetch={false}>First page</Link>}
          {nextCursor && <Link className="button button-outline" href={contentHref({ ...query, cursor: nextCursor })}
            prefetch={false}>Next page</Link>}
        </nav>
      )}
    </EnquiryFrame>
  );
}
