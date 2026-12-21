import "server-only";

import { z } from "zod";
import { contentSlug } from "@/lib/content-slug";
import { parsePublicListQuery, type PublicListQuery } from "./public-pagination";
import { publicClient, publicProviderProblem } from "./public-supabase";
import { readPublicReviewCursor, workflowKey, writePublicReviewCursor } from "./workflow-cursor";

const publicReview = z.strictObject({
  id: z.uuid(),
  displayName: z.string().min(1).refine((value) => [...value].length <= 100),
  feedback: z.string().min(1).refine((value) => [...value].length <= 6000),
  mentorshipSlug: contentSlug.nullable(),
  evidence: z.array(z.strictObject({ id: z.uuid(), path: z.string() })),
  publishedAt: z.iso.datetime(),
}).refine(({ id, evidence }) => evidence.every((item) => item.path === `/api/v1/public/reviews/${id}/evidence/${item.id}`));

const listResult = z.strictObject({
  outcome: z.literal("ok"),
  items: z.array(publicReview).max(50),
  nextPosition: z.tuple([z.iso.datetime(), z.uuid()]).nullable(),
});

export type PublicReviewListQuery = PublicListQuery & { mentorshipSlug?: string };

export function parsePublicReviewListQuery(params: URLSearchParams): PublicReviewListQuery | null {
  const values = params.getAll("mentorshipSlug");
  if (values.length > 1) return null;
  const filter = contentSlug.optional().safeParse(values[0]);
  if (!filter.success) return null;
  const page = new URLSearchParams(params);
  page.delete("mentorshipSlug");
  const query = parsePublicListQuery(page);
  return query && { ...query, mentorshipSlug: filter.data };
}

export async function listPublicReviews(query: PublicReviewListQuery) {
  const client = publicClient();
  const key = workflowKey();
  if (!client || !key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const mentorshipSlug = query.mentorshipSlug ?? null;
  const position = query.cursor ? readPublicReviewCursor(query.cursor, key, mentorshipSlug) : null;
  if (query.cursor && position === null) return { problem: "INVALID_REQUEST" } as const;
  const { data, error, status } = await client.rpc("list_tc_public_reviews", {
    p_mentorship_slug: mentorshipSlug,
    p_after_published_at: position?.[0] ?? null,
    p_after_id: position?.[1] ?? null,
    p_limit: query.limit,
  });
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "invalid") return { problem: "INVALID_REQUEST" } as const;
  const result = listResult.safeParse(data);
  if (!result.success) return { problem: "INTERNAL_ERROR" } as const;
  const { items, nextPosition } = result.data;
  const nextCursor = nextPosition && writePublicReviewCursor(nextPosition, key, mentorshipSlug);
  return { data: { items, nextCursor } } as const;
}
