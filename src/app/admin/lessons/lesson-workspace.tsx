import Link from "next/link";
import { redirect } from "next/navigation";
import type { ProblemCode } from "@/lib/server/api";
import { parseAdminLessonListQuery } from "@/lib/server/admin-lessons";
import { EnquiryFrame } from "../enquiries/inbox";
import styles from "../enquiries/inbox.module.css";

const lessonsPath = "/admin/lessons";
type LessonQuery = NonNullable<ReturnType<typeof parseAdminLessonListQuery>>;
export type SearchValues = Record<string, string | string[] | undefined>;

export function lessonsSearch({ cohortCode, ...values }: SearchValues) {
  if (Array.isArray(cohortCode)) return null;
  const params = new URLSearchParams();
  for (const [name, value] of Object.entries(values)) {
    if (typeof value === "string") params.append(name, value);
    else value?.forEach((item) => params.append(name, item));
  }
  return parseAdminLessonListQuery(cohortCode ?? "TC27", params);
}

export function lessonsHref(query?: Partial<LessonQuery>, lesson?: string) {
  const path = lesson ? `${lessonsPath}/${encodeURIComponent(lesson)}` : lessonsPath;
  const params = new URLSearchParams();
  if (query?.cohortCode && query.cohortCode !== "TC27") params.set("cohortCode", query.cohortCode);
  if (query?.cursor) params.set("cursor", query.cursor);
  if (query?.limit && query.limit !== 20) params.set("limit", String(query.limit));
  return params.size ? `${path}?${params}` : path;
}

export function LessonsProblem({ problem }: { problem: ProblemCode }) {
  if (problem === "SIGN_IN_REQUIRED") redirect("/sign-in");
  const message = problem === "ACCESS_DENIED"
    ? "Open the Admin Dashboard to verify your founder access."
    : problem === "INVALID_REQUEST" || problem === "RESOURCE_UNAVAILABLE"
      ? "This lesson workspace is unavailable. Open the lesson list to start again."
      : problem === "RATE_LIMITED"
        ? "Too many requests. Try again shortly."
        : "Lessons are temporarily unavailable. Try again shortly.";
  return (
    <EnquiryFrame title="Lessons" back={{ href: "/admin", label: "Admin Dashboard" }}>
      <div className={styles.panel}>
        <p role="status">{message}</p>
        {problem === "INVALID_REQUEST" || problem === "RESOURCE_UNAVAILABLE"
          ? <Link href={lessonsPath} prefetch={false}>Open the lesson list</Link>
          : null}
      </div>
    </EnquiryFrame>
  );
}
