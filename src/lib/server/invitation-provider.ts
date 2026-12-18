import "server-only";

import { z } from "zod";

type InvitationMessage = { outboxId: string; from: string; to: string; subject: string; text: string };

export type DeliveryOutcome = { state: "accepted"; providerId: string }
  | { state: "failed" | "uncertain"; code: string };

export type InvitationProvider = {
  accepts: (email: string) => boolean;
  send: (message: InvitationMessage) => Promise<DeliveryOutcome>;
};

const providerId = z.string().regex(/^[A-Za-z0-9_.@-]{1,160}$/);
const resendReceipt = z.object({ id: providerId });
const mailpitReceipt = z.object({ ID: providerId });
const mailpitSearch = z.object({ messages_count: z.number().int().nonnegative(), messages: z.array(mailpitReceipt).nullable() });
const mailpitOrigin = "http://127.0.0.1:55324";

function uncertain(code: string): DeliveryOutcome {
  return { state: "uncertain", code };
}

function responseFailure(status: number): DeliveryOutcome {
  if (status === 408 || status === 409 || status >= 500) return uncertain("DELIVERY_OUTCOME_UNKNOWN");
  return { state: "failed", code: status === 429 ? "DELIVERY_RATE_LIMITED" : "DELIVERY_REJECTED" };
}

export function localInvitationProvider(simulation?: "failed" | "uncertain"): InvitationProvider {
  return {
    accepts: (email) => /@example\.(?:test|invalid)$/i.test(email),
    async send(message) {
      if (simulation) return { state: simulation, code: "LOCAL_DELIVERY_SIMULATION" };

      const nameAddress = /^([^<>\r\n]+) <([^<>\r\n]+)>$/.exec(message.from);
      const email = nameAddress?.[2] ?? message.from;
      if (!z.email().safeParse(email).success) return { state: "failed", code: "DELIVERY_PAYLOAD_UNAVAILABLE" };

      // Use the outbox ID to find an earlier capture if the local HTTP response was lost.
      // Resend enforces the same key at its send API instead.
      const tag = `tc27-${message.outboxId}`;
      const query = new URLSearchParams({ query: `tag:${tag}`, limit: "1" });
      const signal = AbortSignal.timeout(10_000);
      try {
        const previous = await fetch(`${mailpitOrigin}/api/v1/search?${query}`, { signal, redirect: "error" });
        if (!previous.ok) return uncertain("LOCAL_DELIVERY_LOOKUP_UNAVAILABLE");
        const search = mailpitSearch.safeParse(await previous.json());
        if (!search.success) return uncertain("LOCAL_DELIVERY_LOOKUP_UNAVAILABLE");
        const captured = search.data.messages?.[0];
        if (captured) return { state: "accepted", providerId: captured.ID };
        if (search.data.messages_count > 0) return uncertain("LOCAL_DELIVERY_LOOKUP_UNAVAILABLE");

        const response = await fetch(`${mailpitOrigin}/api/v1/send`, {
          method: "POST", redirect: "error", signal,
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ From: { Email: email, ...(nameAddress ? { Name: nameAddress[1] } : {}) },
            To: [{ Email: message.to }], Subject: message.subject, Text: message.text, Tags: [tag] }),
        });
        if (!response.ok) return responseFailure(response.status);
        const receipt = mailpitReceipt.safeParse(await response.json());
        return receipt.success ? { state: "accepted", providerId: receipt.data.ID } : uncertain("DELIVERY_OUTCOME_UNKNOWN");
      } catch {
        return uncertain("DELIVERY_OUTCOME_UNKNOWN");
      }
    },
  };
}

export function resendPreviewInvitationProvider(apiKey: string, testRecipient: string): InvitationProvider {
  return {
    accepts: (email) => email === testRecipient,
    async send(message) {
      try {
        const response = await fetch("https://api.resend.com/emails", {
          method: "POST", redirect: "error", signal: AbortSignal.timeout(10_000),
          headers: { "Content-Type": "application/json", Authorization: `Bearer ${apiKey}`, "Idempotency-Key": message.outboxId },
          body: JSON.stringify({ from: message.from, to: [message.to], subject: message.subject, text: message.text }),
        });
        if (!response.ok) return responseFailure(response.status);
        const receipt = resendReceipt.safeParse(await response.json());
        return receipt.success ? { state: "accepted", providerId: receipt.data.id } : uncertain("DELIVERY_OUTCOME_UNKNOWN");
      } catch {
        return uncertain("DELIVERY_OUTCOME_UNKNOWN");
      }
    },
  };
}
