import type { Metadata } from "next";
import Link from "next/link";
import { enquiryStateLabels, enquiryStates } from "@/lib/enquiries";
import { inboxActor, listEnquiries } from "@/lib/server/enquiries";
import { EnquiryFrame, EnquiryProblem, EnquiryTime, enquiryInboxHref, inboxSearch } from "./inbox";
import styles from "./inbox.module.css";

export const metadata: Metadata = { title: "Enquiries" };

type Props = { searchParams: Promise<Record<string, string | string[] | undefined>> };

function messageExcerpt(message: string) {
  const characters = Array.from(message);
  return characters.length > 180 ? `${characters.slice(0, 180).join("").trimEnd()}…` : message;
}

export default async function EnquiryInbox({ searchParams }: Props) {
  const caller = await inboxActor();
  if (caller.problem) return <EnquiryProblem problem={caller.problem} />;

  const query = inboxSearch(await searchParams);
  if (!query) return <EnquiryProblem problem="INVALID_REQUEST" />;

  const result = await listEnquiries(caller.access, query);
  if (result.problem) return <EnquiryProblem problem={result.problem} />;

  const { items, nextCursor } = result.data;
  return (
    <EnquiryFrame title="Enquiries" back={{ href: "/admin", label: "Admin Dashboard" }}>
      <nav aria-label="Filter enquiries by status">
        <ul className={styles.filters}>
          {([undefined, ...enquiryStates] as const).map((state) => (
            <li key={state ?? "all"}>
              <Link
                className="button button-outline"
                href={enquiryInboxHref({ state, limit: query.limit })}
                aria-current={state === query.state ? "page" : undefined}
                prefetch={false}
              >
                {state ? enquiryStateLabels[state] : "All"}
              </Link>
            </li>
          ))}
        </ul>
      </nav>

      {items.length > 0 ? (
        <ul className={styles.entries} role="list" aria-label="TC27 enquiries">
          {items.map((entry) => (
            <li className={styles.panel} key={entry.id}>
              <div className={styles.entryTop}>
                <h2><Link href={enquiryInboxHref(query, entry.id)} prefetch={false}>{entry.name}</Link></h2>
                <span className={styles.state}>{enquiryStateLabels[entry.state]}</span>
              </div>
              <dl className={styles.meta}>
                <div><dt>Return email</dt><dd>{entry.email}</dd></div>
                <div><dt>Received</dt><dd><EnquiryTime value={entry.receivedAt} /></dd></div>
              </dl>
              <p className={styles.message}>{messageExcerpt(entry.message)}</p>
            </li>
          ))}
        </ul>
      ) : (
        <div className={styles.panel}><p role="status">No enquiries match this filter.</p></div>
      )}

      {(query.cursor || nextCursor) && (
        <nav className={styles.pagination} aria-label="Enquiry pages">
          {query.cursor && (
            <Link className="button button-outline" href={enquiryInboxHref({ ...query, cursor: undefined })} prefetch={false}>
              First page
            </Link>
          )}
          {nextCursor && (
            <Link className="button button-outline" href={enquiryInboxHref({ ...query, cursor: nextCursor })} prefetch={false}>
              Next page
            </Link>
          )}
        </nav>
      )}
    </EnquiryFrame>
  );
}
