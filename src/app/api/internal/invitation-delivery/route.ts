import { timingSafeEqual } from "node:crypto";
import { z } from "zod";
import { apiHandler, readJson } from "@/lib/server/api";
import { invitationDeliveryConfig, runInvitationDelivery } from "@/lib/server/invitation-delivery";

const inputSchema = z.strictObject({ simulation: z.enum(["failed", "uncertain"]).optional() });
export const maxDuration = 60;

function validTrigger(request: Request, secret: string) {
  const expected = Buffer.from(`Bearer ${secret}`);
  const provided = Buffer.from(request.headers.get("Authorization") ?? "");
  return provided.length === expected.length && timingSafeEqual(provided, expected);
}

export const POST = apiHandler(async (response, request: Request) => {
  const environment = process.env.TC_ENV ?? "local";
  const secret = process.env.TC_DELIVERY_RUN_SECRET;
  if ((environment !== "local" && environment !== "preview") || !secret || !/^[\x21-\x7e]{32,256}$/.test(secret)) {
    return response.problem("RESOURCE_UNAVAILABLE");
  }
  if (!validTrigger(request, secret)) return response.problem("ACCESS_DENIED");

  let simulation: "failed" | "uncertain" | undefined;
  const length = request.headers.get("content-length");
  const hasBody = request.body && (length === null
    ? request.headers.has("content-type") || request.headers.has("transfer-encoding")
    : length !== "0");
  if (hasBody) {
    const input = await readJson(request, inputSchema, 1024);
    if (input.problem) return response.problem(input.problem);
    simulation = input.data.simulation;
  }
  if (simulation && environment !== "local") return response.problem("ACCESS_DENIED");

  const config = invitationDeliveryConfig(simulation);
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  const result = await runInvitationDelivery(config);
  return result ? response.json(result) : response.problem("TEMPORARILY_UNAVAILABLE");
});
