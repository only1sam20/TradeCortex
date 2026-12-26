import "server-only";

import { z } from "zod";

const policyFormat = z.strictObject({
  version: z.string().regex(/^[A-Za-z0-9][A-Za-z0-9._-]{0,79}(?![\s\S])/),
  blockedPhrases: z.array(z.string().trim().min(1).max(100)).min(1).max(500),
});

const contactDetails = /@|\b(?:https?:|www\.)|\b[a-z0-9-]+\.[a-z]{2,}\b|[0-9](?:[ ().+-]*[0-9]){6}/iu;

function normalizedWords(text: string) {
  if (/\p{C}/u.test(text.replace(/[\t\n\r]/g, ""))) return null;
  const letters = text.normalize("NFKD").replace(/\p{M}/gu, "").toLowerCase();
  if (letters.match(/\p{L}/gu)?.some((letter) => !/\p{Script=Latin}/u.test(letter))) return null;
  return letters.replace(/[^\p{L}\p{N}]+/gu, " ").trim();
}

export function screenedReviewPolicy(environment: string, displayName: string, feedback: string) {
  if (environment !== "local" && environment !== "preview") return null;
  const raw = process.env.TC_REVIEW_AUTO_APPROVAL_POLICY;
  if (!raw || raw.length > 65000) return null;
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return null;
  }
  const policy = policyFormat.safeParse(parsed);
  if (!policy.success) return null;

  const name = normalizedWords(displayName);
  const body = normalizedWords(feedback);
  if (!name || !body || contactDetails.test(displayName.normalize("NFKC")) || contactDetails.test(feedback.normalize("NFKC"))) return null;

  for (const entry of policy.data.blockedPhrases) {
    const phrase = normalizedWords(entry);
    if (!phrase || ` ${name} `.includes(` ${phrase} `) || ` ${body} `.includes(` ${phrase} `)) return null;
  }
  return policy.data.version;
}
