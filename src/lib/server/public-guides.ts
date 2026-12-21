import "server-only";

import { createClient } from "@supabase/supabase-js";
import { z } from "zod";
import { guideSlug, guideVideoUrl } from "@/lib/guide-links";
import type { ProblemCode } from "./api";
import { authConfig } from "./config";
import { readGuideCursor, workflowKey, writeGuideCursor } from "./workflow-cursor";

const guideCard = z.strictObject({
  slug: guideSlug,
  title: z.string().min(1).refine((value) => [...value].length <= 160),
});
const guide = guideCard.extend({
  body: z.string().min(1).refine((value) => [...value].length <= 20000),
  youtubeUrl: guideVideoUrl.nullable(),
});
const listResult = z.strictObject({
  outcome: z.literal("ok"),
  items: z.array(guideCard).max(50),
  nextSlug: guideSlug.nullable(),
});
const detailResult = z.strictObject({ outcome: z.literal("ok"), guide });
const listQuery = z.strictObject({
  cursor: z.string().min(1).max(512).optional(),
  limit: z.string().regex(/^\d{1,2}(?![\s\S])/).transform(Number).pipe(z.number().int().min(1).max(50)).optional(),
});

function publicClient() {
  const config = authConfig();
  if (!config) return null;
  return createClient(config.url, config.key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: (input, init) => fetch(input, { ...init, cache: "no-store" }) },
  });
}

function publicProviderProblem(error: { code: string }, status: number): { problem: ProblemCode } {
  if (status === 429) return { problem: "RATE_LIMITED" };
  if (status === 0 || status >= 500 || error.code === "PGRST202") return { problem: "TEMPORARILY_UNAVAILABLE" };
  return { problem: "INTERNAL_ERROR" };
}

export function parsePublicGuideListQuery(params: URLSearchParams) {
  if (new Set(params.keys()).size !== params.size) return null;
  const result = listQuery.safeParse(Object.fromEntries(params));
  if (!result.success) return null;
  return { cursor: result.data.cursor, limit: result.data.limit ?? 20 };
}

export async function listPublicGuides(query: NonNullable<ReturnType<typeof parsePublicGuideListQuery>>) {
  const client = publicClient();
  const key = workflowKey();
  if (!client || !key) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const afterSlug = query.cursor ? readGuideCursor(query.cursor, key) : null;
  if (query.cursor && afterSlug === null) return { problem: "INVALID_REQUEST" } as const;
  const { data, error, status } = await client.rpc("list_tc_public_guides", {
    p_after_slug: afterSlug, p_limit: query.limit,
  });
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "invalid") return { problem: "INVALID_REQUEST" } as const;
  const result = listResult.safeParse(data);
  if (!result.success) return { problem: "INTERNAL_ERROR" } as const;
  const { items, nextSlug } = result.data;
  const nextCursor = nextSlug === null ? null : writeGuideCursor(nextSlug, key);
  return { data: { items, nextCursor } } as const;
}

export async function readPublicGuide(slug: string) {
  if (!guideSlug.safeParse(slug).success) return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const client = publicClient();
  if (!client) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const { data, error, status } = await client.rpc("read_tc_public_guide", { p_slug: slug });
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const result = detailResult.safeParse(data);
  return result.success ? { data: result.data.guide } as const : { problem: "INTERNAL_ERROR" } as const;
}
