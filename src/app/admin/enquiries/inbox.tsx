import type { ReactNode } from "react";
import Link from "next/link";
import { redirect } from "next/navigation";
import type { ProblemCode } from "@/lib/server/api";
import { parseInboxQuery } from "@/lib/server/enquiries";
import styles from "./inbox.module.css";

const inboxPath = "/admin/enquiries";
type InboxQuery = NonNullable<ReturnType<typeof parseInboxQuery>>;
type QueryValues = Record<string, string | string[] | undefined>;

const receivedTime = new Intl.DateTimeFormat("en-GB", {
  dateStyle: "medium",
  timeStyle: "short",
  timeZone: "Africa/Lagos",
});

export function EnquiryTime({ value }: { value: string }) {
  return <time dateTime={value}>{receivedTime.format(new Date(value))} WAT</time>;
}

export function inboxSearch(values: QueryValues) {
  const params = new URLSearchParams();
  for (const [name, value] of Object.entries(values)) {
    if (typeof value === "string") params.append(name, value);
    else value?.forEach((item) => params.append(name, item));
  }
  return parseInboxQuery(params);
}

export function enquiryInboxHref(query?: InboxQuery | null, id?: string) {
  const path = id ? `${inboxPath}/${encodeURIComponent(id)}` : inboxPath;
  const params = new URLSearchParams();
  if (query?.state) params.set("state", query.state);
  if (query?.cursor) params.set("cursor", query.cursor);
  if (query && query.limit !== 20) params.set("limit", String(query.limit));
  return params.size ? `${path}?${params}` : path;
}

export function EnquiryFrame({ title, back, children }: {
  title: string;
  back: { href: string; label: string };
  children: ReactNode;
}) {
  return (
    <main className={`container ${styles.inbox}`} id="main-content" tabIndex={-1}>
      <header className={styles.heading}>
        <Link href={back.href} prefetch={false}>{back.label}</Link>
        <h1>{title}</h1>
      </header>
      {children}
    </main>
  );
}

export function EnquiryProblem({ problem }: { problem: ProblemCode }) {
  if (problem === "SIGN_IN_REQUIRED") redirect("/sign-in");

  const message = problem === "ACCESS_DENIED"
    ? "Open the Admin Dashboard to verify your founder access."
    : problem === "INVALID_REQUEST"
      ? "This inbox link is unavailable. Open the inbox to start again."
      : problem === "RATE_LIMITED"
        ? "Too many requests. Try again shortly."
        : "Enquiries are temporarily unavailable. Try again shortly.";

  return (
    <EnquiryFrame title="Enquiries" back={{ href: "/admin", label: "Admin Dashboard" }}>
      <div className={styles.panel}>
        <p role="status">{message}</p>
        {problem === "INVALID_REQUEST" && <Link href={inboxPath} prefetch={false}>Open the inbox</Link>}
      </div>
    </EnquiryFrame>
  );
}
