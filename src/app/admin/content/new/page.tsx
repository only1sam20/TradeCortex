import type { Metadata } from "next";
import { founderContentAccess } from "@/lib/server/admin-content";
import { EnquiryFrame } from "../../enquiries/inbox";
import { ContentEditor } from "../content-editor";
import { contentHref, contentSearch, ContentProblem, type SearchValues } from "../content-workspace";

export const metadata: Metadata = { title: "New content" };

export default async function NewContentPage({ searchParams }: { searchParams: Promise<SearchValues> }) {
  const caller = await founderContentAccess();
  if (caller.problem) return <ContentProblem problem={caller.problem} />;
  const query = contentSearch(await searchParams);
  if (!query) return <ContentProblem problem="INVALID_REQUEST" />;
  return (
    <EnquiryFrame title="New content" back={{ href: contentHref({ kind: query.kind }), label: "Back to content" }}>
      <ContentEditor initialKind={query.kind} />
    </EnquiryFrame>
  );
}
