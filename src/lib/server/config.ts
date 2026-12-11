import "server-only";

function origin(value: string | undefined, local: boolean) {
  if (!value) return null;

  try {
    const url = new URL(value);
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
    if (url.origin !== value || (local ? !loopback : url.protocol !== "https:" || loopback)) {
      return null;
    }
    if (url.protocol === "https:" || (local && url.protocol === "http:")) return url;
  } catch {
    return null;
  }
  return null;
}

export function authConfig() {
  const environment = process.env.TC_ENV ?? "local";
  const deployedEnvironment = process.env.VERCEL_ENV;
  if (!["local", "preview", "production"].includes(environment)) return null;
  if (deployedEnvironment && deployedEnvironment !== (environment === "local" ? "development" : environment)) {
    return null;
  }

  const local = environment === "local";
  const app = origin(process.env.TC_APP_ORIGIN, local);
  const supabase = origin(process.env.SUPABASE_URL, local);
  const key = process.env.SUPABASE_PUBLISHABLE_KEY?.trim();
  if (!app || !supabase || !key?.startsWith("sb_publishable_")) return null;

  return { appOrigin: app.origin, url: supabase.origin, key, secureCookies: app.protocol === "https:" };
}

export type AuthConfig = NonNullable<ReturnType<typeof authConfig>>;
