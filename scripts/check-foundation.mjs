import assert from "node:assert/strict";
import { createHmac } from "node:crypto";

const target = new URL(process.env.TC_APP_ORIGIN ?? "http://localhost:3000");
assert.equal(process.env.TC_ENV ?? "local", "local");
assert.ok(["localhost", "127.0.0.1", "[::1]"].includes(target.hostname), "Use the local app and synthetic fixtures");

const password = "TC27-local-fixture-2026!";
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;

function request(path, init) {
  return fetch(new URL(path, target), { redirect: "manual", ...init });
}

function checkPrivate(response) {
  assert.match(response.headers.get("Cache-Control") ?? "", /\bno-store\b/);
}

function checkApi(response, status) {
  assert.equal(response.status, status);
  checkPrivate(response);
  assert.match(response.headers.get("X-Request-Id") ?? "", uuid);
}

function signIn(email, candidate = password, origin = target.origin) {
  return request("/api/v1/auth/sign-in", {
    method: "POST",
    headers: { "Origin": origin, "Content-Type": "application/json" },
    body: JSON.stringify({ email, password: candidate }),
  });
}

async function checkProblem(response, status, code) {
  checkApi(response, status);
  assert.match(response.headers.get("Content-Type") ?? "", /^application\/problem\+json/);
  const body = await response.json();
  assert.equal(body.code, code);
  assert.equal(body.status, status);
  assert.equal(body.requestId, response.headers.get("X-Request-Id"));
}

function accountCookie(response) {
  const chunks = response.headers.getSetCookie().filter((cookie) => /^tc_session(?:\.\d+)?=/.test(cookie));
  assert.ok(chunks.length > 0);
  for (const cookie of chunks) {
    assert.match(cookie, /; HttpOnly\b/i);
    assert.match(cookie, /; SameSite=lax\b/i);
    assert.match(cookie, /; Path=\/(?:;|$)/i);
    if (target.protocol === "https:") assert.match(cookie, /; Secure\b/i);
  }
  return chunks.map((chunk) => chunk.split(";", 1)[0]).join("; ");
}

function totp(secret) {
  const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
  const key = [];
  let bits = 0;
  let packed = 0;
  for (const letter of secret.replace(/=+$/, "").toUpperCase()) {
    const value = alphabet.indexOf(letter);
    assert.ok(value >= 0, "Invalid test authenticator key format");
    packed = (packed << 5) | value;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      key.push((packed >> bits) & 0xff);
    }
  }
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000)));
  const mac = createHmac("sha1", Buffer.from(key)).update(counter).digest();
  const offset = mac.at(-1) & 0x0f;
  return String((mac.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, "0");
}

async function verifyFounderAssurance(cookie) {
  const { createServerClient } = await import("@supabase/ssr");
  const provider = new URL(process.env.SUPABASE_URL);
  assert.ok(["localhost", "127.0.0.1", "[::1]"].includes(provider.hostname), "Use the local Supabase project");

  const values = new Map(cookie.split("; ").map((entry) => {
    const separator = entry.indexOf("=");
    return [entry.slice(0, separator), decodeURIComponent(entry.slice(separator + 1))];
  }));
  const auth = createServerClient(provider.origin, process.env.SUPABASE_PUBLISHABLE_KEY, {
    cookieOptions: { name: "tc_session" },
    cookies: {
      getAll: () => Array.from(values, ([name, value]) => ({ name, value })),
      setAll: (changes) => {
        for (const { name, value } of changes) {
          if (value) values.set(name, value);
          else values.delete(name);
        }
      },
    },
  });

  const factor = await auth.auth.mfa.enroll({ factorType: "totp", friendlyName: "Local foundation check" });
  assert.ok(factor.data, "Could not enrol synthetic founder factor");
  try {
    const verified = await auth.auth.mfa.challengeAndVerify({ factorId: factor.data.id, code: totp(factor.data.totp.secret) });
    assert.ok(!verified.error, "Could not verify synthetic founder factor");

    const aal2 = Array.from(values, ([name, value]) => `${name}=${encodeURIComponent(value)}`).join("; ");
    const session = await request("/api/v1/auth/session", { headers: { Cookie: aal2 } });
    checkApi(session, 200);
    const state = await session.json();
    assert.equal(state.assuranceLevel, "aal2");
    assert.ok(state.verifiedFactors.some(({ id }) => id === factor.data.id));

    const admin = await request("/admin", { headers: { Cookie: aal2 } });
    assert.equal(admin.status, 200);
    checkPrivate(admin);
    assert.match(await admin.text(), /Founder access verified/);
    console.log("PASS local Supabase Auth TOTP challenge and AAL2 founder gate");
    return aal2;
  } finally {
    const cleanup = await auth.auth.mfa.unenroll({ factorId: factor.data.id });
    assert.ok(!cleanup.error, "Could not clean up synthetic founder factor");
  }
}

for (const [path, title] of [["/", "TradeCortex"], ["/tc27", "TC27"]]) {
  const response = await request(path);
  assert.equal(response.status, 200);
  assert.match(response.headers.get("X-Robots-Tag") ?? "", /noindex/);
  assert.match(await response.text(), new RegExp(title));
}
console.log("PASS public app shell and local indexing controls");

for (const path of ["/student", "/admin"]) {
  const response = await request(path);
  assert.ok([303, 307, 308].includes(response.status));
  assert.equal(new URL(response.headers.get("Location"), target).pathname, "/sign-in");
  checkPrivate(response);
}

const visitor = await request("/api/v1/auth/session");
checkApi(visitor, 200);
assert.deepEqual(await visitor.json(), { actor: "visitor", assuranceLevel: null, verifiedFactors: [] });
console.log("PASS signed-out session and private page redirects");

if (process.argv.includes("--public-only")) process.exit(0);

const invalidOrigin = await signIn("active@example.test", password, "https://cross-origin.example.test");
await checkProblem(invalidOrigin, 403, "ACCESS_DENIED");
await checkProblem(await request("/api/v1/auth/sign-in", { method: "POST" }), 403, "ACCESS_DENIED");
await checkProblem(await request("/api/v1/auth/sign-in", {
  method: "POST",
  headers: { Referer: `${target.origin}/sign-in`, "Content-Type": "text/plain" },
}), 415, "UNSUPPORTED_MEDIA_TYPE");
await checkProblem(await request("/api/v1/auth/sign-in", {
  method: "POST",
  headers: { Origin: target.origin, "Content-Type": "application/json" },
  body: "{".repeat(4097),
}), 400, "INVALID_REQUEST");
await checkProblem(await signIn("not-an-email"), 422, "VALIDATION_FAILED");
const badPassword = await signIn("active@example.test", "Wrong-local-fixture-password!");
assert.equal(badPassword.headers.get("WWW-Authenticate"), 'Session realm="TradeCortex"');
await checkProblem(badPassword, 401, "INVALID_CREDENTIALS");
console.log("PASS same-origin enforcement, input validation and generic credential failure");

for (const [fixture, actor, expected] of [
  ["active", "account", /Your TC27 enrolment is active/],
  ["invited", "account", /have access to TC27/],
  ["paused", "account", /have access to TC27/],
  ["other-cohort", "account", /have access to TC27/],
  ["founder", "founder_admin", /Verify with your authenticator/],
]) {
  const signedIn = await signIn(`${fixture}@example.test`);
  checkApi(signedIn, 200);
  const state = await signedIn.json();
  assert.equal(state.actor, actor);
  assert.equal(state.assuranceLevel, "aal1");
  let cookie = accountCookie(signedIn);

  const path = actor === "founder_admin" ? "/admin" : "/student";
  const privatePage = await request(path, { headers: { Cookie: cookie } });
  assert.equal(privatePage.status, 200);
  checkPrivate(privatePage);
  const content = await privatePage.text();
  assert.match(content, expected);
  if (fixture !== "active") assert.doesNotMatch(content, /Your TC27 enrolment is active/);
  if (actor === "founder_admin") assert.doesNotMatch(content, /Founder access verified/);

  if (fixture === "active") {
    const admin = await request("/admin", { headers: { Cookie: cookie } });
    assert.equal(admin.status, 200);
    assert.match(await admin.text(), /have access to the Admin Dashboard/);

    const session = await request("/api/v1/auth/session", { headers: { Cookie: cookie } });
    checkApi(session, 200);
    assert.deepEqual(await session.json(), state);
  }
  if (fixture === "founder" && process.argv.includes("--founder-assurance")) {
    cookie = await verifyFounderAssurance(cookie);
  }

  const signedOut = await request("/api/v1/auth/sign-out", {
    method: "POST",
    headers: { Cookie: cookie, Origin: target.origin },
  });
  checkApi(signedOut, 204);
  assert.equal(await signedOut.text(), "");
  assert.ok(signedOut.headers.getSetCookie().some((value) => /^tc_session(?:\.\d+)?=;/.test(value) && /max-age=0/i.test(value)));
  console.log(`PASS ${fixture} fixture sign-in, account access decision and sign-out`);
}

const again = await request("/api/v1/auth/sign-out", { method: "POST", headers: { Origin: target.origin } });
checkApi(again, 204);
console.log("PASS idempotent signed-out request");
