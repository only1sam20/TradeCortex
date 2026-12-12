import "server-only";

import { createServerClient, type CookieMethodsServer } from "@supabase/ssr";
import { cookies } from "next/headers";
import { authConfig, type AuthConfig } from "./config";

const scopedCookies = ["__Secure-tc-setup", "__Secure-tc-review", "__Secure-tc-recovery"];
export const founderFactorLabel = "TradeCortex founder";

export function createAuthClient(config: AuthConfig, adapter: CookieMethodsServer) {
  return createServerClient(config.url, config.key, {
    cookies: adapter,
    cookieOptions: {
      name: "tc_session",
      path: "/",
      httpOnly: true,
      sameSite: "lax",
      secure: config.secureCookies,
    },
  });
}

export type AuthClient = ReturnType<typeof createAuthClient>;

export async function requestAccess() {
  const store = await cookies();
  if (!store.getAll().some(({ name }) => isSessionCookie(name))) return { kind: "visitor" } as const;

  const config = authConfig();
  if (!config) return { kind: "unavailable" } as const;
  const client = createAuthClient(config, {
    getAll: () => store.getAll(),
    // The proxy writes session refreshes before protected pages render.
    setAll() {},
  });
  const access = await currentAccess(client);
  return access.kind === "account" ? { ...access, client } : access;
}

export function isSessionCookie(name: string) {
  return name === "tc_session" || /^tc_session\.\d+$/.test(name);
}

export async function authForMutation(config: AuthConfig) {
  const store = await cookies();
  const currentCookies = new Map(store.getAll().map(({ name, value }) => [name, value]));
  const pending = new Map<string, Parameters<NonNullable<CookieMethodsServer["setAll"]>>[0][number]>();
  const client = createAuthClient(config, {
    getAll: () => Array.from(currentCookies, ([name, value]) => ({ name, value })),
    setAll: (changes) => {
      for (const change of changes) {
        currentCookies.set(change.name, change.value);
        pending.set(change.name, change);
      }
    },
  });

  return {
    client,
    clearBrowserSession() {
      for (const name of currentCookies.keys()) {
        if (isSessionCookie(name)) {
          pending.set(name, {
            name,
            value: "",
            options: { maxAge: 0, path: "/", httpOnly: true, sameSite: "lax", secure: config.secureCookies },
          });
        }
      }
      for (const name of scopedCookies) {
        pending.set(name, {
          name,
          value: "",
          options: { maxAge: 0, path: "/", httpOnly: true, sameSite: "lax", secure: true },
        });
      }
    },
    commitCookies() {
      for (const { name, value, options } of pending.values()) store.set(name, value, options);
    },
  };
}

function isUnavailable(error: { status?: number }) {
  return error.status === undefined || error.status === 0 || error.status >= 500;
}

export type SessionState = {
  actor: "visitor" | "account" | "founder_admin";
  assuranceLevel: "aal1" | "aal2" | null;
  verifiedFactors: { id: string; label: string }[];
};

export const visitorSession: SessionState = {
  actor: "visitor",
  assuranceLevel: null,
  verifiedFactors: [],
};

const passwordFreshnessSeconds = 10 * 60;

export async function currentAccess(client: AuthClient) {
  const { data: { user }, error } = await client.auth.getUser();
  if (error?.name === "AuthSessionMissingError") return { kind: "visitor" } as const;
  if (error?.status === 429) return { kind: "rate-limited" } as const;
  if (error && isUnavailable(error)) return { kind: "unavailable" } as const;
  if (error || !user?.email_confirmed_at) return { kind: "visitor" } as const;

  const { data, error: claimsError } = await client.auth.getClaims();
  if (claimsError?.status === 429) return { kind: "rate-limited" } as const;
  if (claimsError && isUnavailable(claimsError)) return { kind: "unavailable" } as const;
  if (claimsError || data?.claims.sub !== user.id) return { kind: "visitor" } as const;

  const { data: access, error: accessError, status } = await client.rpc("current_access");
  if (status === 429) return { kind: "rate-limited" } as const;
  if (accessError || typeof access?.founderAdmin !== "boolean" || !Array.isArray(access.activeCohortCodes)) {
    return { kind: "unavailable" } as const;
  }

  const factors = access.founderAdmin ? user.factors ?? [] : [];
  const totpFactors = factors.filter((factor) => factor.factor_type === "totp").map((factor) => ({
    id: factor.id,
    status: factor.status,
    label: factor.friendly_name?.trim().slice(0, 80) || "Authenticator app",
  }));
  const now = Math.floor(Date.now() / 1000);
  const hasRecentPassword = access.founderAdmin && Array.isArray(data.claims.amr)
    && data.claims.amr.some((entry) => entry && typeof entry === "object"
      && entry.method === "password" && Number.isInteger(entry.timestamp)
      && entry.timestamp <= now && entry.timestamp >= now - passwordFreshnessSeconds);
  const session: SessionState = {
    actor: access.founderAdmin ? "founder_admin" : "account",
    assuranceLevel: data.claims.aal === "aal2" ? "aal2" : "aal1",
    verifiedFactors: totpFactors.filter(({ status }) => status === "verified").map(({ id, label }) => ({ id, label })),
  };

  return {
    kind: "account",
    userId: user.id,
    hasRecentPassword,
    hasVerifiedFactor: factors.some((factor) => factor.status === "verified"),
    totpFactors,
    session,
    activeCohortCodes: access.activeCohortCodes.filter((code: unknown): code is string => typeof code === "string"),
  } as const;
}
