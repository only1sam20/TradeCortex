import "server-only";

import { z } from "zod";
import { contentSlug } from "@/lib/content-slug";
import { guideVideoUrl } from "@/lib/guide-links";
import type { PublicListQuery } from "./public-pagination";
import { publicClient, publicProviderProblem } from "./public-supabase";
import { readPublicSlugCursor, workflowKey, writePublicSlugCursor } from "./workflow-cursor";

export { parsePublicListQuery as parsePublicGuideListQuery } from "./public-pagination";

const cursorScope = "public-guides";

const guideCard = z.strictObject({
  slug: contentSlug,
  title: z.string().min(1).refine((value) => [...value].length <= 160),
});
const guide = guideCard.extend({
  body: z.string().min(1).refine((value) => [...value].length <= 20000),
  youtubeUrl: guideVideoUrl.nullable(),
});
const listResult = z.strictObject({
  outcome: z.literal("ok"),
  items: z.array(guideCard).max(50),
  nextSlug: contentSlug.nullable(),
});
const detailResult = z.strictObject({ outcome: z.literal("ok"), guide });

export async function listPublicGuides(query: PublicListQuery) {
  const client = publicClient();
  const key = workflowKey();
  if (!client || !key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const afterSlug = query.cursor ? readPublicSlugCursor(query.cursor, key, cursorScope) : null;
  if (query.cursor && afterSlug === null) return { problem: "INVALID_REQUEST" } as const;
  const { data, error, status } = await client.rpc("list_tc_public_guides", {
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

export async function readPublicGuide(slug: string) {
  if (!contentSlug.safeParse(slug).success) return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const client = publicClient();
  if (!client) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const { data, error, status } = await client.rpc("read_tc_public_guide", { p_slug: slug });
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const result = detailResult.safeParse(data);
  return result.success ? { data: result.data.guide } as const : { problem: "INTERNAL_ERROR" } as const;
}
