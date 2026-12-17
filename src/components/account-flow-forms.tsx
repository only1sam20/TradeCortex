"use client";

import Link from "next/link";
import { useEffect, useRef, useState, type FormEvent } from "react";
import { studentPasswordMaximumBytes, studentPasswordMinimum, validStudentPassword } from "@/lib/student-password";
import { useHydrated } from "@/lib/use-hydrated";
import styles from "./account.module.css";

function post(path: string, body: Record<string, FormDataEntryValue | null>) {
  return fetch(`/api/v1/${path}`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
}

function useLinkProof(initiallyReady: boolean, fragmentKey: string, path: string, field: string) {
  const [state, setState] = useState<"checking" | "ready" | "unavailable" | "try_later">("checking");
  const attempted = useRef(false);
  useEffect(() => {
    if (attempted.current) return;
    attempted.current = true;
    const proof = new URLSearchParams(window.location.hash.slice(1)).get(fragmentKey);
    if (window.location.hash) window.history.replaceState(window.history.state, "", `${window.location.pathname}${window.location.search}`);
    async function prepare() {
      if (!proof) {
        await Promise.resolve();
        setState(initiallyReady ? "ready" : "unavailable");
        return;
      }
      try {
        const response = await post(path, { [field]: proof });
        setState(response.ok ? "ready" : response.status === 429 || response.status >= 500 ? "try_later" : "unavailable");
      } catch {
        setState("try_later");
      }
    }
    void prepare();
  }, [field, fragmentKey, initiallyReady, path]);
  return state;
}

function PasswordField({ current = false }: { current?: boolean }) {
  return (
    <label className={styles.field}>
      {current ? "Password" : "New password"}
      <input name="password" type="password" autoComplete={current ? "current-password" : "new-password"} required
        maxLength={current ? 256 : undefined} aria-describedby={current ? undefined : "password-help"} />
      {!current && <small id="password-help">{passwordRequirements}</small>}
    </label>
  );
}

const unavailable = "This service is temporarily unavailable. Try again shortly.";
const retry = "Too many attempts. Try again shortly.";
const passwordRequirements = `Use at least ${studentPasswordMinimum} characters and up to ${studentPasswordMaximumBytes} bytes.`;

export function StudentSetupForm({ initiallyReady, signedIn }: { initiallyReady: boolean; signedIn: boolean }) {
  const proof = useLinkProof(initiallyReady, "token", "invitations/prepare", "token");
  const ready = useHydrated();
  const [existing, setExisting] = useState(signedIn);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [complete, setComplete] = useState<"signin" | "student" | null>(null);
  const [expired, setExpired] = useState(false);

  async function submit(event?: FormEvent<HTMLFormElement>) {
    event?.preventDefault();
    if (!ready || busy) return;
    const values = event ? new FormData(event.currentTarget) : null;
    const password = values?.get("password");
    if (!existing && (typeof password !== "string" || !validStudentPassword(password))) {
      setMessage(passwordRequirements);
      return;
    }
    setBusy(true);
    setMessage("");
    try {
      if (existing && values) {
        const signin = await post("auth/sign-in", { email: values.get("email"), password: values.get("password") });
        if (!signin.ok) {
          setMessage(signin.status === 429 ? retry : signin.status >= 500 ? unavailable : "Check your email address and password.");
          return;
        }
      }

      const response = await post("invitations/accept", existing
        ? { mode: "use_current_account" }
        : { mode: "create_account", password: password ?? null });
      if (response.ok) {
        const result = await response.json();
        setComplete(result.signInRequired ? "signin" : "student");
        return;
      }

      const problem = await response.json();
      if (response.status === 410) setExpired(true);
      else if (response.status === 401 || problem.code === "SIGN_IN_TO_CONTINUE") {
        setExisting(true);
        setMessage("Sign in with the email address that received this invitation.");
      } else if (response.status === 403) setMessage("Use the account that received this invitation.");
      else if (problem.code === "SETUP_IN_PROGRESS") setMessage("Account setup is already in progress. Try again shortly.");
      else if (response.status === 422) setMessage("Choose a password that meets the requirements.");
      else setMessage(response.status === 429 ? retry : unavailable);
    } catch {
      setMessage(unavailable);
    } finally {
      setBusy(false);
    }
  }

  if (complete) return <><p role="status">Your TC27 enrolment is active.</p>
    <Link href={complete === "signin" ? "/sign-in" : "/student"}>{complete === "signin" ? "Sign in" : "Open the Student Portal"}</Link></>;
  if (proof === "checking") return <p role="status">Checking your invitation…</p>;
  if (proof === "try_later") return <p role="status">Open your invitation link again in a moment.</p>;
  if (proof === "unavailable" || expired) return <><p role="status">This invitation is unavailable. Ask Sam for a new link.</p><Link href="/sign-in">Sign in</Link></>;

  return (
    <>
      <p>{existing ? "Use the account that received the invitation." : "Choose a password to activate your approved place."}</p>
      {signedIn && existing && <button className="button button-outline" type="button" disabled={!ready || busy} onClick={() => void submit()}>
        Continue with signed-in account
      </button>}
      <form className={styles.form} onSubmit={submit} method="post" aria-busy={busy} key={String(existing)}>
        {existing && <label className={styles.field}>Email address<input name="email" type="email" autoComplete="username" maxLength={254} required /></label>}
        <PasswordField current={existing} />
        <button className="button button-primary" type="submit" disabled={!ready || busy}>
          {busy ? "Activating…" : existing ? "Sign in and activate" : "Activate my place"}
        </button>
        <p className={styles.error} role="alert" hidden={!message}>{message}</p>
      </form>
      <button className="button button-outline" type="button" disabled={!ready || busy} onClick={() => { setExisting(!existing); setMessage(""); }}>
        {existing ? "Create a new account" : "I already have an account"}
      </button>
      <Link href="/recover">Forgot your password?</Link>
    </>
  );
}

export function RequestRecoveryForm() {
  const ready = useHydrated();
  const [status, setStatus] = useState<"idle" | "sending" | "sent">("idle");
  const [message, setMessage] = useState("");
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!ready || status !== "idle") return;
    const email = new FormData(event.currentTarget).get("email");
    setStatus("sending");
    setMessage("");
    try {
      const response = await post("auth/recovery", { email });
      if (response.status === 202) {
        setStatus("sent");
        return;
      }
      setMessage(response.status === 429 ? retry : response.status === 422 ? "Enter a valid email address." : unavailable);
    } catch {
      setMessage(unavailable);
    }
    setStatus("idle");
  }
  if (status === "sent") return <p role="status">If the address is eligible, we’ll send recovery instructions.</p>;
  return <form className={styles.form} onSubmit={submit} method="post" aria-busy={status === "sending"}>
    <label className={styles.field}>Email address<input name="email" type="email" autoComplete="username" maxLength={254} required /></label>
    <button className="button button-primary" type="submit" disabled={!ready || status === "sending"}>
      {status === "sending" ? "Requesting…" : "Send recovery instructions"}
    </button>
    <p className={styles.error} role="alert" hidden={!message}>{message}</p>
  </form>;
}

export function CompleteRecoveryForm({ initiallyReady }: { initiallyReady: boolean }) {
  const proof = useLinkProof(initiallyReady, "token_hash", "auth/recovery/verify", "tokenHash");
  const ready = useHydrated();
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [complete, setComplete] = useState(false);
  const [expired, setExpired] = useState(false);
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!ready || busy) return;
    const password = new FormData(event.currentTarget).get("password");
    if (typeof password !== "string" || !validStudentPassword(password)) {
      setMessage(passwordRequirements);
      return;
    }
    setBusy(true);
    setMessage("");
    try {
      const response = await post("auth/recovery/complete", { password });
      if (response.status === 204) setComplete(true);
      else if (response.status === 410) setExpired(true);
      else setMessage(response.status === 422 ? "Choose a password that meets the requirements." : response.status === 429 ? retry : unavailable);
    } catch {
      setMessage(unavailable);
    } finally {
      setBusy(false);
    }
  }

  if (complete) return <><p role="status">Your password has been reset.</p><Link href="/sign-in">Sign in</Link></>;
  if (proof === "checking") return <p role="status">Checking your recovery link…</p>;
  if (proof !== "ready" || expired) return <>
    <p role="status">{proof === "try_later" ? "Open the recovery link again in a moment." : "This recovery link is unavailable."}</p>
    <Link href="/recover">Request another recovery link</Link>
  </>;
  return <form className={styles.form} onSubmit={submit} method="post" aria-busy={busy}>
    <PasswordField />
    <button className="button button-primary" type="submit" disabled={!ready || busy}>{busy ? "Saving…" : "Reset password"}</button>
    <p className={styles.error} role="alert" hidden={!message}>{message}</p>
  </form>;
}
