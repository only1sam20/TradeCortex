import Link from "next/link";
import { redirect } from "next/navigation";
import type { ProblemCode } from "@/lib/server/api";
import { parseContentQuery, type ContentQuery } from "@/lib/server/admin-content";
import { EnquiryFrame } from "../enquiries/inbox";
import styles from "../enquiries/inbox.module.css";

export type SearchValues = Record<string, string | string[] | undefined>;
const contentPath = "/admin/content";

export function contentSearch(values: SearchValues) {
  const params = new URLSearchParams();
  for (const [name, value] of Object.entries(values)) {
    if (typeof value === "string") params.append(name, value);
    else value?.forEach((item) => params.append(name, item));
  }
  return parseContentQuery(params);
}

export function contentHref(query?: Partial<ContentQuery>, entry?: string) {
  const path = entry ? `${contentPath}/${encodeURIComponent(entry)}` : contentPath;
  const params = new URLSearchParams();
  if (query?.kind) params.set("kind", query.kind);
  if (query?.cursor) params.set("cursor", query.cursor);
  if (query?.limit && query.limit !== 20) params.set("limit", String(query.limit));
  return params.size ? `${path}?${params}` : path;
}

export function ContentProblem({ problem }: { problem: ProblemCode }) {
  if (problem === "SIGN_IN_REQUIRED") redirect("/sign-in");
  const message = problem === "ACCESS_DENIED"
    ? "Open the Admin Dashboard to verify your founder access."
    : problem === "INVALID_REQUEST"
      ? "This content workspace link is unavailable."
      : problem === "RATE_LIMITED"
        ? "Too many requests. Try again shortly."
        : "The content workspace is temporarily unavailable. Try again shortly.";
  return (
    <EnquiryFrame title="Content" back={{ href: "/admin", label: "Admin Dashboard" }}>
      <div className={styles.panel}>
        <p role="status">{message}</p>
        {problem === "INVALID_REQUEST" && <Link href={contentPath} prefetch={false}>Open the content list</Link>}
      </div>
    </EnquiryFrame>
  );
}
