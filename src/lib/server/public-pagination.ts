import "server-only";

import { z } from "zod";

const listQuery = z.strictObject({
  cursor: z.string().min(1).max(512).optional(),
  limit: z.string().regex(/^\d{1,2}(?![\s\S])/).transform(Number).pipe(z.number().int().min(1).max(50)).optional(),
});

export type PublicListQuery = { cursor?: string; limit: number };

export function parsePublicListQuery(params: URLSearchParams): PublicListQuery | null {
  if (new Set(params.keys()).size !== params.size) return null;
  const result = listQuery.safeParse(Object.fromEntries(params));
  if (!result.success) return null;
  return { cursor: result.data.cursor, limit: result.data.limit ?? 20 };
}
