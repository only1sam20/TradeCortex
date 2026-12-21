import "server-only";

import { lstat, readFile } from "node:fs/promises";
import { join } from "node:path";
import { z } from "zod";
import { type PublicRead, publicClient, publicProviderProblem } from "./public-supabase";

const selectedProfile = z.strictObject({
  outcome: z.literal("ok"),
  profile: z.strictObject({
    name: z.string().min(1).refine((value) => [...value].length <= 120),
    body: z.string().min(1).refine((value) => [...value].length <= 20000),
    photoAssetRef: z.string().nullable(),
  }),
});

const portraitFilename = /^founder-[a-z0-9][a-z0-9_-]{0,55}\.(webp|png|jpe?g)(?![\s\S])/;
const portraitTypes = { webp: "image/webp", png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg" } as const;
const maxPortraitBytes = 4 * 1024 * 1024;
const portraitPath = "/api/v1/public/about/photo";

async function readPublishedProfile(): Promise<PublicRead<z.infer<typeof selectedProfile>["profile"]>> {
  const client = publicClient();
  if (!client) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const { data, error, status } = await client.rpc("read_tc_public_founder");
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const result = selectedProfile.safeParse(data);
  return result.success ? { data: result.data.profile } as const : { problem: "INTERNAL_ERROR" } as const;
}

async function findPortrait(reference: string | null) {
  const match = reference && portraitFilename.exec(reference);
  if (!match) return null;
  const file = join(process.cwd(), "assets", "founder-portraits", match[0]);
  const info = await lstat(file).catch(() => null);
  if (!info?.isFile() || info.size < 1 || info.size > maxPortraitBytes) return null;
  return { filename: match[0], contentType: portraitTypes[match[1] as keyof typeof portraitTypes] };
}

export async function readPublicFounder(): Promise<PublicRead<{ name: string; body: string; photoPath: string | null }>> {
  const published = await readPublishedProfile();
  if (published.problem) return published;
  const { name, body, photoAssetRef } = published.data;
  const portrait = await findPortrait(photoAssetRef);
  return { data: { name, body, photoPath: portrait ? portraitPath : null } } as const;
}

export async function readPublicFounderPhoto(): Promise<PublicRead<{ bytes: Uint8Array<ArrayBuffer>; contentType: string }>> {
  const published = await readPublishedProfile();
  if (published.problem) return published;
  const portrait = await findPortrait(published.data.photoAssetRef);
  if (!portrait) return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const contents = await readFile(join(process.cwd(), "assets", "founder-portraits", portrait.filename));
  return { data: { bytes: new Uint8Array(contents), contentType: portrait.contentType } } as const;
}
