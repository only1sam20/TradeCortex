import "server-only";

import { createClient } from "@supabase/supabase-js";
import type { ProblemCode } from "./api";
import { authConfig } from "./config";

export type PublicRead<T> = { data: T; problem?: never } | { data?: never; problem: ProblemCode };

export function publicClient() {
  const config = authConfig();
  if (!config) return null;
  return createClient(config.url, config.key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: (input, init) => fetch(input, { ...init, cache: "no-store" }) },
  });
}

export function publicProviderProblem(error: { code: string }, status: number): PublicRead<never> {
  if (status === 429) return { problem: "RATE_LIMITED" };
  if (status === 0 || status >= 500 || error.code === "PGRST202") return { problem: "TEMPORARILY_UNAVAILABLE" };
  return { problem: "INTERNAL_ERROR" };
}
