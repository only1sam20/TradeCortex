import type { Metadata } from "next";
import { founderLessonAccess } from "@/lib/server/admin-lessons";
import { EnquiryFrame as AdminFrame } from "../../enquiries/inbox";
import { LessonEditor } from "../lesson-editor";
import { lessonsHref, lessonsSearch, LessonsProblem, type SearchValues } from "../lesson-workspace";

export const metadata: Metadata = { title: "New lesson" };

export default async function NewLessonPage({ searchParams }: { searchParams: Promise<SearchValues> }) {
  const caller = await founderLessonAccess();
  if (caller.problem) return <LessonsProblem problem={caller.problem} />;
  const query = lessonsSearch(await searchParams);
  if (!query) return <LessonsProblem problem="INVALID_REQUEST" />;
  return (
    <AdminFrame title={`New ${query.cohortCode} lesson`} back={{ href: lessonsHref(query), label: "Back to lessons" }}>
      <LessonEditor cohortCode={query.cohortCode} />
    </AdminFrame>
  );
}
