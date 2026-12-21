import "server-only";

import { z } from "zod";
import { contentSlug } from "@/lib/content-slug";
import type { PublicListQuery } from "./public-pagination";
import { publicClient, publicProviderProblem } from "./public-supabase";
import { readPublicSlugCursor, workflowKey, writePublicSlugCursor } from "./workflow-cursor";

export { parsePublicListQuery as parsePublicMentorshipListQuery } from "./public-pagination";

const cursorScope = "public-mentorships";
const mentorshipCard = z.strictObject({
  slug: contentSlug,
  title: z.string().min(1).refine((value) => [...value].length <= 160),
  body: z.string().min(1).refine((value) => [...value].length <= 20000),
});
const listResult = z.strictObject({
  outcome: z.literal("ok"),
  items: z.array(mentorshipCard).max(50),
  nextSlug: contentSlug.nullable(),
});

export async function listPublicMentorships(query: PublicListQuery) {
  const client = publicClient();
  const key = workflowKey();
  if (!client || !key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const afterSlug = query.cursor ? readPublicSlugCursor(query.cursor, key, cursorScope) : null;
  if (query.cursor && afterSlug === null) return { problem: "INVALID_REQUEST" } as const;
  const { data, error, status } = await client.rpc("list_tc_public_mentorships", {
    p_after_slug: afterSlug, p_limit: query.limit,
  });
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "invalid") return { problem: "INVALID_REQUEST" } as const;
  const result = listResult.safeParse(data);
  if (!result.success) return { problem: "INTERNAL_ERROR" } as const;
  const { items, nextSlug } = result.data;
  const nextCursor = nextSlug === null ? null : writePublicSlugCursor(nextSlug, key, cursorScope);
  return { data: { items, nextCursor } } as const;
}
