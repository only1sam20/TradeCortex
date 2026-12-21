import "server-only";

import { createClient } from "@supabase/supabase-js";
import { z } from "zod";
import { authConfig } from "./config";
import { type PublicRead, publicProviderProblem } from "./public-supabase";

const derivativeLimit = 4 * 1024 * 1024;
const derivativeTypes = {
  "image/webp": [".webp"],
  "image/png": [".png"],
  "image/jpeg": [".jpg", ".jpeg"],
} as const;
const mediaType = z.enum(["image/webp", "image/png", "image/jpeg"]);
const publicId = z.uuid();
const evidenceSource = z.strictObject({
  outcome: z.literal("ok"),
  displayKey: z.string().max(90),
  mediaType,
  revisionId: publicId,
});
type EvidenceSource = z.infer<typeof evidenceSource>;

function evidenceClient() {
  const config = authConfig();
  const key = process.env.SUPABASE_SECRET_KEY?.trim();
  if (!config || !key?.startsWith("sb_secret_")) return null;
  return createClient(config.url, key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: (input, init) => fetch(input, { ...init, cache: "no-store" }) },
  });
}

async function lookupSource(client: NonNullable<ReturnType<typeof evidenceClient>>, reviewId: string, evidenceId: string)
  : Promise<PublicRead<EvidenceSource>> {
  const { data, error, status } = await client.rpc("read_tc_review_evidence", {
    p_review_id: reviewId, p_evidence_id: evidenceId,
  });
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" };
  const result = evidenceSource.safeParse(data);
  if (!result.success) return { problem: "INTERNAL_ERROR" };
  const source = result.data;
  const prefix = `display/${source.revisionId}/${evidenceId}`;
  if (!derivativeTypes[source.mediaType].some((extension) => source.displayKey === prefix + extension)) {
    return { problem: "RESOURCE_UNAVAILABLE" };
  }
  return { data: source };
}

async function readBounded(stream: ReadableStream): Promise<Uint8Array<ArrayBuffer> | null> {
  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!(value instanceof Uint8Array) || value.byteLength > derivativeLimit - size) return null;
      chunks.push(value);
      size += value.byteLength;
    }
  } finally {
    await reader.cancel().catch(() => undefined);
    reader.releaseLock();
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return bytes;
}

function marker(bytes: Uint8Array, at: number, expected: readonly number[]) {
  return expected.every((value, index) => bytes[at + index] === value);
}

function matchesRaster(bytes: Uint8Array<ArrayBuffer>, type: EvidenceSource["mediaType"]) {
  switch (type) {
    case "image/jpeg":
      return bytes.length >= 4 && marker(bytes, 0, [0xff, 0xd8, 0xff])
        && marker(bytes, bytes.length - 2, [0xff, 0xd9]);
    case "image/png":
      return bytes.length >= 45 && marker(bytes, 0, [137, 80, 78, 71, 13, 10, 26, 10])
        && marker(bytes, 8, [0, 0, 0, 13, 73, 72, 68, 82])
        && marker(bytes, bytes.length - 12, [0, 0, 0, 0, 73, 69, 78, 68]);
    case "image/webp":
      return bytes.length >= 20 && marker(bytes, 0, [82, 73, 70, 70])
        && new DataView(bytes.buffer).getUint32(4, true) === bytes.length - 8
        && marker(bytes, 8, [87, 69, 66, 80, 86, 80, 56]) && [32, 76, 88].includes(bytes[15]);
  }
}

export async function readPublicReviewEvidence(reviewId: string, evidenceId: string)
  : Promise<PublicRead<{ bytes: Uint8Array<ArrayBuffer>; contentType: EvidenceSource["mediaType"] }>> {
  if (!publicId.safeParse(reviewId).success || !publicId.safeParse(evidenceId).success) {
    return { problem: "RESOURCE_UNAVAILABLE" };
  }
  const client = evidenceClient();
  if (!client) return { problem: "TEMPORARILY_UNAVAILABLE" };

  const source = await lookupSource(client, reviewId.toLowerCase(), evidenceId.toLowerCase());
  if (source.problem) return source;
  const { displayKey, mediaType } = source.data;
  const { data, error } = await client.storage.from("review-evidence").download(displayKey).asStream();
  if (error) {
    if (error.status === 429) return { problem: "RATE_LIMITED" };
    if (error.status === 404 || error.status === 400 || error.statusCode === "404") {
      return { problem: "RESOURCE_UNAVAILABLE" };
    }
    return { problem: "TEMPORARILY_UNAVAILABLE" };
  }
  if (!data) return { problem: "RESOURCE_UNAVAILABLE" };
  const bytes = await readBounded(data).catch(() => null);
  if (!bytes || !matchesRaster(bytes, mediaType)) return { problem: "RESOURCE_UNAVAILABLE" };

  // The provider download may finish after a founder withdraws approval or consent.
  const current = await lookupSource(client, reviewId.toLowerCase(), evidenceId.toLowerCase());
  if (current.problem) return current;
  if (current.data.displayKey !== displayKey || current.data.mediaType !== mediaType) {
    return { problem: "RESOURCE_UNAVAILABLE" };
  }
  return { data: { bytes, contentType: mediaType } };
}
