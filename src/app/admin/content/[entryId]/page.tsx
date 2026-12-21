import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { contentEtag, contentId, founderContentAccess, readAdminContent } from "@/lib/server/admin-content";
import { EnquiryFrame } from "../../enquiries/inbox";
import { ContentEditor } from "../content-editor";
import { contentLabels } from "../content-kinds";
import { contentHref, ContentProblem } from "../content-workspace";

export const metadata: Metadata = { title: "Edit content" };

export default async function ContentDetailPage({ params }: { params: Promise<{ entryId: string }> }) {
  const caller = await founderContentAccess();
  if (caller.problem) return <ContentProblem problem={caller.problem} />;
  const id = contentId.safeParse((await params).entryId.toLowerCase());
  if (!id.success) notFound();
  const result = await readAdminContent(caller.access, id.data);
  if (result.problem === "RESOURCE_UNAVAILABLE") notFound();
  if (result.problem) return <ContentProblem problem={result.problem} />;
  const record = result.data;
  return (
    <EnquiryFrame title={`Edit ${contentLabels[record.kind].toLowerCase()}`}
      back={{ href: contentHref({ kind: record.kind }), label: "Back to content" }}>
      <ContentEditor key={record.id} initialEntry={record} initialEtag={contentEtag(result.version)} />
    </EnquiryFrame>
  );
}
