import Link from "next/link";
import { redirect } from "next/navigation";
import { parseRosterQuery } from "@/lib/server/admissions";
import type { ProblemCode } from "@/lib/server/api";
import { EnquiryFrame as AdminFrame } from "../enquiries/inbox";
import styles from "../enquiries/inbox.module.css";

type RosterQuery = NonNullable<ReturnType<typeof parseRosterQuery>>;
export type RosterSearchValues = Record<string, string | string[] | undefined>;

export function rosterSearch(values: RosterSearchValues) {
  const params = new URLSearchParams();
  for (const [name, value] of Object.entries(values)) {
    if (typeof value === "string") params.append(name, value);
    else value?.forEach((item) => params.append(name, item));
  }
  if (!params.has("cohortCode")) params.set("cohortCode", "TC27");
  return parseRosterQuery(params);
}

export function rosterHref(query?: RosterQuery | null, enrolmentId?: string) {
  const path = enrolmentId ? `/admin/students/${encodeURIComponent(enrolmentId)}` : "/admin/students";
  const params = new URLSearchParams();
  if (query?.cohortCode && query.cohortCode !== "TC27") params.set("cohortCode", query.cohortCode);
  if (query?.state) params.set("state", query.state);
  if (query?.cursor) params.set("cursor", query.cursor);
  if (query && query.limit !== 20) params.set("limit", String(query.limit));
  return params.size ? `${path}?${params}` : path;
}

export function AdmissionsProblem({ problem }: { problem: ProblemCode }) {
  if (problem === "SIGN_IN_REQUIRED") redirect("/sign-in");

  const message = problem === "ACCESS_DENIED"
    ? "Open the Admin Dashboard to verify your founder access."
    : problem === "INVALID_REQUEST" || problem === "RESOURCE_UNAVAILABLE"
      ? "This roster link is unavailable. Open the student roster to start again."
      : problem === "RATE_LIMITED"
        ? "Too many requests. Try again shortly."
        : "The student roster is temporarily unavailable. Try again shortly.";

  return (
    <AdminFrame title="Student roster" back={{ href: "/admin", label: "Admin Dashboard" }}>
      <div className={styles.panel}>
        <p role="status">{message}</p>
        {(problem === "INVALID_REQUEST" || problem === "RESOURCE_UNAVAILABLE") && (
          <Link href="/admin/students" prefetch={false}>Open the student roster</Link>
        )}
      </div>
    </AdminFrame>
  );
}
