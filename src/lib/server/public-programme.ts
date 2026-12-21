import "server-only";

import { z } from "zod";
import { type PublicRead, publicClient, publicProviderProblem } from "./public-supabase";

const publicText = (limit: number) => z.string().min(1).refine((value) => [...value].length <= limit);
const phase = z.strictObject({
  phase: z.enum(["teaching", "guidance"]),
  plannedMonths: z.number().int().positive(),
  startsOn: z.iso.date().nullable(),
  endsOn: z.iso.date().nullable(),
});
const scheduleEntry = z.strictObject({
  title: publicText(160),
  topic: publicText(160),
  startsAt: z.iso.datetime().nullable(),
});
const enquiryPath = publicText(512).refine((value) => value.startsWith("/") && !value.startsWith("//")
  && !value.includes("\\") && !/\p{Cc}/u.test(value));
const programme = z.strictObject({
  code: z.literal("TC27"),
  title: publicText(160),
  body: publicText(20000),
  timeZone: z.literal("Africa/Lagos"),
  phases: z.array(phase).max(2).refine((phases) => new Set(phases.map(({ phase }) => phase)).size === phases.length),
  schedule: z.array(scheduleEntry),
  enquiryPath: enquiryPath.nullable(),
});
const programmeResult = z.strictObject({ outcome: z.literal("ok"), programme });

export type PublicProgrammePhase = z.infer<typeof phase>;

export async function readPublicProgramme(cohortCode: string): Promise<PublicRead<z.infer<typeof programme>>> {
  if (cohortCode !== "TC27") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const client = publicClient();
  if (!client) return { problem: "TEMPORARILY_UNAVAILABLE" } as const;
  const { data, error, status } = await client.rpc("read_tc_public_programme", { p_cohort_code: cohortCode });
  if (error) return publicProviderProblem(error, status);
  if (data?.outcome === "unavailable") return { problem: "RESOURCE_UNAVAILABLE" } as const;
  const result = programmeResult.safeParse(data);
  return result.success ? { data: result.data.programme } as const : { problem: "INTERNAL_ERROR" } as const;
}
