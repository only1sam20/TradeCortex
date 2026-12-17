import "server-only";

import { createClient } from "@supabase/supabase-js";
import { z } from "zod";
import { authConfig } from "./config";
import { decryptInvitation } from "./invitation-secrets";
import { localInvitationProvider, resendPreviewInvitationProvider, type DeliveryOutcome } from "./invitation-provider";

const leaseSchema = z.object({ outboxId: z.uuid(), leaseId: z.uuid() });
const jobSchema = leaseSchema.extend({
  keyRef: z.string().min(1).max(128),
  tokenDigest: z.string().regex(/^[a-f0-9]{64}$/), ciphertext: z.string().regex(/^(?:[a-f0-9]{2})+$/).max(8192),
  recipientEmail: z.email().max(254),
});
const claimShape = z.object({ cleared: z.number().int().nonnegative(), jobs: z.array(z.unknown()).max(4) });

type Simulation = "failed" | "uncertain";

export function invitationDeliveryConfig(simulation?: Simulation) {
  const environment = process.env.TC_ENV ?? "local";
  const config = authConfig();
  const secret = process.env.SUPABASE_SECRET_KEY?.trim();
  if (!config || !secret?.startsWith("sb_secret_") || (environment !== "local" && environment !== "preview")) return null;

  const provider = environment === "local" ? localInvitationProvider(simulation) : previewProvider();
  if (!provider) return null;
  const client = createClient(config.url, secret, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  return { client, provider, origin: config.appOrigin };
}

function previewProvider() {
  const key = process.env.RESEND_API_KEY?.trim();
  const email = process.env.TC_RESEND_TEST_RECIPIENT?.trim().toLowerCase();
  if (!key?.startsWith("re_") || !email || !z.email().max(254).safeParse(email).success) return null;
  return resendPreviewInvitationProvider(key, email);
}

function expectedSetupLink(setupUrl: string, origin: string) {
  try {
    const url = new URL(setupUrl);
    return url.origin === origin && url.pathname === "/setup" && !url.username && !url.password;
  } catch {
    return false;
  }
}

export async function runInvitationDelivery(config: NonNullable<ReturnType<typeof invitationDeliveryConfig>>) {
  const { data, error } = await config.client.rpc("claim_tc27_delivery", { p_limit: 4 });
  if (error) return null;
  const claim = claimShape.safeParse(data);
  if (!claim.success) return null;

  const summary = { claimed: claim.data.jobs.length, cleared: claim.data.cleared, accepted: 0, failed: 0, uncertain: 0, deferred: 0 };
  for (const record of claim.data.jobs) {
    const claimedLease = leaseSchema.safeParse(record);
    if (!claimedLease.success) {
      summary.deferred++;
      continue;
    }
    const lease = { p_id: claimedLease.data.outboxId, p_lease: claimedLease.data.leaseId };
    const parsed = jobSchema.safeParse(record);
    const job = parsed.success ? parsed.data : null;
    const payload = job && decryptInvitation(job.ciphertext, job.keyRef, job.tokenDigest);
    let outcome: DeliveryOutcome;
    if (!job || !payload || !expectedSetupLink(payload.setupUrl, config.origin)) {
      outcome = { state: "failed", code: "DELIVERY_PAYLOAD_UNAVAILABLE" };
    } else if (!config.provider.accepts(job.recipientEmail)) {
      outcome = { state: "failed", code: "DELIVERY_DESTINATION_UNAVAILABLE" };
    } else {
      const prepared = await config.client.rpc("prepare_tc27_delivery", lease);
      if (prepared.error || prepared.data !== true) {
        summary.deferred++;
        continue;
      }
      outcome = await config.provider.send({ outboxId: job.outboxId, from: payload.from, to: job.recipientEmail,
        subject: payload.subject, text: payload.text });
    }

    const settled = await config.client.rpc("settle_tc27_delivery", {
      ...lease, p_outcome: outcome.state, p_provider_id: outcome.state === "accepted" ? outcome.providerId : null,
      p_code: outcome.state === "accepted" ? null : outcome.code,
    });
    const state: unknown = settled.data;
    if (!settled.error && (state === "accepted" || state === "failed" || state === "uncertain")) summary[state]++;
    else summary.deferred++;
  }
  return summary;
}
