import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { setTimeout as wait } from "node:timers/promises";

const mailpitUrl = "http://127.0.0.1:55324";
const invitationSubject = "Set up your TradeCortex account";
const recoverySubject = "Reset your TradeCortex password";
const roster = "/api/v1/admin/enrolments";

async function mailpit(path) {
  const response = await fetch(`${mailpitUrl}${path}`, { redirect: "error", signal: AbortSignal.timeout(5000) });
  assert.equal(response.status, 200, "Local Mailpit must be available");
  return response.json();
}

async function messages(email, subject) {
  const query = new URLSearchParams({ query: `to:${email}`, limit: "20" });
  const result = await mailpit(`/api/v1/search?${query}`);
  return (result.messages ?? []).filter((item) => item.Subject === subject);
}

async function captureProof(email, subject, count, appOrigin, path, parameter) {
  const deadline = Date.now() + 10_000;
  let captured;
  do {
    captured = await messages(email, subject);
    if (captured.length >= count) break;
    await wait(250);
  } while (Date.now() < deadline);
  assert.equal(captured.length, count, `Expected ${count} captured ${subject} message(s)`);
  assert.ok(typeof captured[0].ID === "string", "Mailpit returned a message identifier");

  const message = await mailpit(`/api/v1/message/${encodeURIComponent(captured[0].ID)}`);
  assert.ok(message.To?.some(({ Address }) => Address.toLowerCase() === email), "Mailpit captured the intended recipient");
  const urls = `${message.Text ?? ""}\n${message.HTML ?? ""}`.match(/https?:\/\/[^\s<>"']+/g) ?? [];
  for (const candidate of urls) {
    let link;
    try { link = new URL(candidate); } catch { continue; }
    if (link.origin !== appOrigin || link.pathname !== path || link.search) continue;
    const proof = new URLSearchParams(link.hash.slice(1)).get(parameter);
    if (proof && /^[A-Za-z0-9_-]{20,512}$/.test(proof)) return proof;
  }
  throw new Error(`Captured message must carry a first-party ${path} link in its fragment`);
}

function scopedCookie(response, name) {
  const value = response.headers.getSetCookie().find((header) => header.startsWith(`${name}=`));
  assert.ok(value && new RegExp(`^${name}=[^;]+;`).test(value), "A scoped proof cookie was issued");
  assert.ok(/; HttpOnly\b/i.test(value) && /; Secure\b/i.test(value) && /; SameSite=lax\b/i.test(value),
    "Scoped proof uses HttpOnly, Secure and SameSite=Lax");
  assert.ok(!response.headers.getSetCookie().some((header) => /^tc_session(?:\.\d+)?=/.test(header)),
    "A scoped proof does not carry an account session");
  return value.split(";", 1)[0];
}

function generatedPassword() {
  return `Local-activation-${randomBytes(18).toString("base64url")}!`;
}

export async function checkActivation({ request, checkApi, checkProblem, accountCookie, appOrigin, founderCookie }) {
  const provider = new URL(process.env.SUPABASE_URL);
  const local = ["localhost", "127.0.0.1", "[::1]"];
  assert.ok((process.env.TC_ENV ?? "local") === "local" && local.includes(new URL(appOrigin).hostname) && local.includes(provider.hostname),
    "Activation smoke requires loopback app and Supabase services");
  const workerSecret = process.env.TC_DELIVERY_RUN_SECRET;
  assert.ok(workerSecret && /^[\x21-\x7e]{32,256}$/.test(workerSecret), "Configure the local invitation worker secret");
  const authSecret = process.env.SUPABASE_SECRET_KEY;
  assert.ok(authSecret?.startsWith("sb_secret_"), "Configure the local Supabase secret key for the existing-account fixture");

  // Fail before creating fixtures when the local capture service is unavailable.
  await mailpit("/api/v1/messages?limit=1");

  const headers = (cookie) => cookie ? { Cookie: cookie } : {};
  const post = (path, body, cookie, extra = {}) => request(path, {
    method: "POST", redirect: "error",
    headers: { Origin: appOrigin, "Content-Type": "application/json", ...headers(cookie), ...extra },
    body: JSON.stringify(body),
  });
  const founderGet = (path) => request(path, { headers: headers(founderCookie) });
  const approve = (body) => post(roster, { cohortCode: "TC27", ...body }, founderCookie);
  function kickWorker(simulation) {
    return request("/api/internal/invitation-delivery", {
      method: "POST", redirect: "error", signal: AbortSignal.timeout(60_000),
      headers: { Authorization: `Bearer ${workerSecret}`, ...(simulation ? { "Content-Type": "application/json" } : {}) },
      ...(simulation ? { body: JSON.stringify({ simulation }) } : {}),
    });
  }

  async function invitationState(id) {
    const response = await founderGet(`${roster}/${id}`);
    checkApi(response, 200);
    const etag = response.headers.get("ETag");
    assert.ok(etag && /^"[A-Za-z0-9_-]+"$/.test(etag), "Roster detail returned a strong ETag");
    return { etag, detail: await response.json() };
  }

  function manageInvitation(id, action, etag) {
    return post(`${roster}/${id}/invitation`, { action }, founderCookie, etag ? { "If-Match": etag } : {});
  }

  const prepare = (token) => post("/api/v1/invitations/prepare", { token });
  const accept = (body, cookie) => post("/api/v1/invitations/accept", body, cookie);
  const signIn = (email, password) => post("/api/v1/auth/sign-in", { email, password });
  const portal = (cookie) => request("/student", { headers: headers(cookie) });
  const signOut = (cookie) => post("/api/v1/auth/sign-out", {}, cookie);

  async function signInStudent(email, password) {
    const response = await signIn(email, password);
    checkApi(response, 200);
    const cookie = accountCookie(response);
    const page = await portal(cookie);
    assert.equal(page.status, 200);
    assert.ok((await page.text()).includes("Your TC27 enrolment is active"), "The activated learner can open the TC27 portal");
    return cookie;
  }

  const tag = randomUUID();
  const learner = { name: `Synthetic activation ${tag}`, email: `activation-${tag}@example.test`, message: "TC27 local enrolment smoke" };
  const learnerPassword = generatedPassword();
  const resetPassword = generatedPassword();

  await checkProblem(await request(`${roster}?cohortCode=TC27`), 401, "SIGN_IN_REQUIRED");
  checkApi(await post("/api/v1/enquiries", learner), 201);
  const inbox = await founderGet("/api/v1/admin/enquiries?state=new");
  checkApi(inbox, 200);
  const enquiry = (await inbox.json()).items.find(({ email }) => email === learner.email);
  assert.ok(enquiry?.id, "The founder sees the newly submitted synthetic enquiry");

  const approvals = await Promise.all([approve({ enquiryId: enquiry.id }), approve({ enquiryId: enquiry.id })]);
  assert.deepEqual(approvals.map(({ status }) => status).sort(), [200, 201], "Concurrent approval reuses one enrolment");
  for (const response of approvals) checkApi(response, response.status);
  const [enrolled, reused] = await Promise.all(approvals.map((response) => response.json()));
  assert.ok(enrolled.id && enrolled.id === reused.id && enrolled.state === "invited");
  assert.equal(enrolled.invitation?.generation, 1);
  assert.equal(enrolled.invitation?.state, "queued");
  const linked = await founderGet(`/api/v1/admin/enquiries/${enquiry.id}`);
  checkApi(linked, 200);
  const entry = await linked.json();
  assert.ok(entry.enrolmentId === enrolled.id && entry.state === "linked", "The enquiry links to the sole enrolment");
  const directRepeat = await approve({ name: learner.name, email: learner.email });
  checkApi(directRepeat, 200);
  assert.ok((await directRepeat.json()).id === enrolled.id, "Direct approval reuses the same cohort place");
  console.log("PASS enquiry approval atomically links one enrolment and queues one invitation");

  const queued = await invitationState(enrolled.id);
  checkApi(await kickWorker("uncertain"), 200);
  const uncertain = await invitationState(enrolled.id);
  assert.equal(uncertain.detail.invitation?.state, "uncertain");
  assert.equal((await messages(learner.email, invitationSubject)).length, 0);
  await checkProblem(await manageInvitation(enrolled.id, "retry_delivery"), 428, "PRECONDITION_REQUIRED");
  await checkProblem(await manageInvitation(enrolled.id, "retry_delivery", queued.etag), 412, "STALE_RECORD");
  const requeued = await manageInvitation(enrolled.id, "retry_delivery", uncertain.etag);
  checkApi(requeued, 202);
  const retry = await requeued.json();
  assert.equal(retry.invitation?.generation, 1);
  assert.equal(retry.invitation?.state, "queued");
  checkApi(await kickWorker(), 200);
  checkApi(await kickWorker(), 200);
  const original = await captureProof(learner.email, invitationSubject, 1, appOrigin, "/setup", "token");
  const accepted = await invitationState(enrolled.id);
  assert.equal(accepted.detail.invitation?.state, "accepted");
  const originalSetup = await prepare(original);
  checkApi(originalSetup, 200);
  const superseded = scopedCookie(originalSetup, "__Secure-tc-setup");

  await checkProblem(await manageInvitation(enrolled.id, "retry_delivery", accepted.etag), 409, "STATE_CONFLICT");
  const replacement = await manageInvitation(enrolled.id, "replace", accepted.etag);
  checkApi(replacement, 202);
  assert.equal((await replacement.json()).invitation?.generation, 2);
  await checkProblem(await prepare(original), 410, "CAPABILITY_UNAVAILABLE");
  await checkProblem(await accept({ mode: "create_account", password: learnerPassword }, superseded), 410, "CAPABILITY_UNAVAILABLE");
  checkApi(await kickWorker(), 200);
  const invite = await captureProof(learner.email, invitationSubject, 2, appOrigin, "/setup", "token");
  assert.ok(invite !== original, "Replacement has a distinct proof");
  console.log("PASS uncertain delivery, versioned same-generation retry, real Mailpit capture and replacement");

  const setup = await prepare(invite);
  checkApi(setup, 200);
  const proof = scopedCookie(setup, "__Secure-tc-setup");
  const activated = await accept({ mode: "create_account", password: learnerPassword }, proof);
  checkApi(activated, 200);
  const activation = await activated.json();
  assert.ok(activation.enrolmentId === enrolled.id && activation.state === "active" && activation.signInRequired === true);
  await checkProblem(await prepare(invite), 410, "CAPABILITY_UNAVAILABLE");
  const learnerSession = await signInStudent(learner.email, learnerPassword);
  assert.equal((await invitationState(enrolled.id)).detail.state, "active");
  console.log("PASS one-use invitation setup, account creation and authenticated TC27 access");

  const { createClient } = await import("@supabase/supabase-js");
  const client = createClient(provider.origin, authSecret, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const existing = { name: `Synthetic existing ${tag}`, email: `existing-${tag}@example.test` };
  const existingPassword = generatedPassword();
  const seeded = await client.auth.admin.createUser({ email: existing.email, password: existingPassword, email_confirm: true });
  assert.ok(!seeded.error && seeded.data.user, "Local Supabase created the synthetic existing account");
  const admitted = await approve(existing);
  checkApi(admitted, 201);
  const admittedId = (await admitted.json()).id;
  checkApi(await kickWorker(), 200);
  const existingInvite = await captureProof(existing.email, invitationSubject, 1, appOrigin, "/setup", "token");
  const existingSetup = await prepare(existingInvite);
  checkApi(existingSetup, 200);
  const existingProof = scopedCookie(existingSetup, "__Secure-tc-setup");
  await checkProblem(await accept({ mode: "use_current_account" }, `${learnerSession}; ${existingProof}`), 403, "ACCESS_DENIED");
  await checkProblem(await accept({ mode: "create_account", password: existingPassword }, existingProof), 409, "SIGN_IN_TO_CONTINUE");

  const existingSignIn = await signIn(existing.email, existingPassword);
  checkApi(existingSignIn, 200);
  const existingSession = accountCookie(existingSignIn);
  const joined = await accept({ mode: "use_current_account" }, `${existingSession}; ${existingProof}`);
  checkApi(joined, 200);
  const linkedAccount = await joined.json();
  assert.ok(linkedAccount.enrolmentId === admittedId && linkedAccount.state === "active" && linkedAccount.signInRequired === false);
  const existingPortal = await portal(existingSession);
  assert.equal(existingPortal.status, 200);
  assert.ok((await existingPortal.text()).includes("Your TC27 enrolment is active"));
  checkApi(await signOut(existingSession), 204);
  console.log("PASS direct admission, address mismatch rejection and existing verified account activation");

  const recovery = "/api/v1/auth/recovery";
  const known = await post(recovery, { email: learner.email });
  const unknown = await post(recovery, { email: `absent-${tag}@example.test` });
  checkApi(known, 202);
  checkApi(unknown, 202);
  const receipt = await known.json();
  assert.deepEqual(receipt, { status: "accepted" });
  assert.deepEqual(await unknown.json(), receipt, "Recovery receipt is independent of account existence");
  const tokenHash = await captureProof(learner.email, recoverySubject, 1, appOrigin, "/recover/reset", "token_hash");
  const verified = await post(`${recovery}/verify`, { tokenHash });
  checkApi(verified, 200);
  const recoveryProof = scopedCookie(verified, "__Secure-tc-recovery");
  const scopedPortal = await portal(recoveryProof);
  assert.ok([302, 303, 307, 308].includes(scopedPortal.status), "Recovery scope cannot open the Student Portal");
  assert.equal(new URL(scopedPortal.headers.get("Location"), appOrigin).pathname, "/sign-in");
  checkApi(await post(`${recovery}/complete`, { password: resetPassword }, recoveryProof), 204);
  await checkProblem(await post(`${recovery}/complete`, { password: resetPassword }, recoveryProof), 410, "CAPABILITY_UNAVAILABLE");
  await checkProblem(await post(`${recovery}/verify`, { tokenHash }), 410, "CAPABILITY_UNAVAILABLE");
  await checkProblem(await signIn(learner.email, learnerPassword), 401, "INVALID_CREDENTIALS");
  checkApi(await signOut(await signInStudent(learner.email, resetPassword)), 204);
  console.log("PASS real recovery mail, scoped and one-use reset proof, new-password sign-in and TC27 access");
}
