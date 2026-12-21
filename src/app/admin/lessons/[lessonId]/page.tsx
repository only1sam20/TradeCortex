import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { founderLessonAccess, lessonEtag, lessonId, readAdminLesson } from "@/lib/server/admin-lessons";
import { EnquiryFrame as AdminFrame } from "../../enquiries/inbox";
import { LessonEditor } from "../lesson-editor";
import { lessonsHref, lessonsSearch, LessonsProblem, type SearchValues } from "../lesson-workspace";

export const metadata: Metadata = { title: "Lesson details" };

type Props = {
  params: Promise<{ lessonId: string }>;
  searchParams: Promise<SearchValues>;
};

export default async function AdminLessonPage({ params, searchParams }: Props) {
  const caller = await founderLessonAccess();
  if (caller.problem) return <LessonsProblem problem={caller.problem} />;
  const id = lessonId.safeParse((await params).lessonId.toLowerCase());
  if (!id.success) notFound();
  const result = await readAdminLesson(caller.access, id.data);
  if (result.problem === "RESOURCE_UNAVAILABLE") notFound();
  if (result.problem) return <LessonsProblem problem={result.problem} />;
  const record = result.data;
  const returnQuery = lessonsSearch(await searchParams);
  const back = returnQuery?.cohortCode === record.cohortCode ? lessonsHref(returnQuery)
    : lessonsHref({ cohortCode: record.cohortCode });
  return (
    <AdminFrame title={record.lesson.title} back={{ href: back, label: "Back to lessons" }}>
      <LessonEditor cohortCode={record.cohortCode} initialLesson={record} initialEtag={lessonEtag(result.version)} />
    </AdminFrame>
  );
}
