import "server-only";

import { z } from "zod";
import { type PublicRead, publicClient, publicProviderProblem } from "./public-supabase";

const homeResult = z.strictObject({
  outcome: z.literal("ok"),
  home: z.strictObject({
    title: z.string().min(1).refine((value) => [...value].length <= 160),
    body: z.string().min(1).refine((value) => [...value].length <= 20000),
    youtubeVideoId: z.string().length(11).regex(/^[A-Za-z0-9_-]{11}$/).nullable(),
  }),
});

export async function readPublicHome(): Promise<PublicRead<z.infer<typeof homeResult>["home"]>> {
  const client = publicClient();
  if (!client) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const { data, error, status } = await client.rpc("read_tc_public_home");
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const result = homeResult.safeParse(data);
  return result.success ? { data: result.data.home } as const : { problem: "INTERNAL_ERROR" } as const;
}
