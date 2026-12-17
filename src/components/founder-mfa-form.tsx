"use client";

import Link from "next/link";
import { useEffect, useRef, useState, type FormEvent } from "react";
import { useHydrated } from "@/lib/use-hydrated";
import styles from "./account.module.css";

const unavailable = "Authenticator verification is temporarily unavailable. Try again shortly.";

type Setup = { factorId: string; uri: string; key: string };
type VerificationMessage = { text: string; signIn?: boolean };
type Action = "enrol" | "verify";

function postMfa(step: "enrol" | "challenge" | "verify", body?: Record<string, FormDataEntryValue | null>) {
  return fetch(`/api/v1/auth/mfa/${step}`, {
    method: "POST",
    ...(body && { headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) }),
  });
}

function failure(status: number, step: Action): VerificationMessage {
  if (status === 401) return { text: "Your session expired. Sign in again.", signIn: true };
  if (status === 403) return { text: "Sign in with your founder password to continue.", signIn: true };
  if (status === 429) return { text: "Too many attempts. Try again shortly." };
  if (step === "enrol" && status === 409) return { text: "Use your current authenticator or reload to continue a pending setup." };
  if (step === "verify" && [404, 409, 422].includes(status)) {
    return { text: "Enter a current six-digit code from your authenticator and try again." };
  }
  return { text: unavailable };
}

export function FounderMfaForm({ factors, pendingFactorId, canEnrol }: {
  factors: { id: string; label: string }[];
  pendingFactorId?: string;
  canEnrol: boolean;
}) {
  const ready = useHydrated();
  const [setup, setSetup] = useState<Setup>();
  const [busy, setBusy] = useState<Action>();
  const [message, setMessage] = useState<VerificationMessage>();
  const pending = useRef(false);
  const setupInstructions = useRef<HTMLParagraphElement>(null);
  const codeInput = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (setup) setupInstructions.current?.focus();
  }, [setup]);

  function start(action: Action) {
    if (!ready || pending.current) return false;
    pending.current = true;
    setBusy(action);
    setMessage(undefined);
    return true;
  }

  function finish() {
    pending.current = false;
    setBusy(undefined);
  }

  async function enrol() {
    if (!start("enrol")) return;
    try {
      const response = await postMfa("enrol");
      if (response.status !== 201) {
        setMessage(failure(response.status, "enrol"));
        return;
      }
      const { factorId, totpUri } = await response.json();
      const uri = new URL(totpUri);
      const key = uri.searchParams.get("secret");
      if (typeof factorId !== "string" || uri.protocol !== "otpauth:" || uri.hostname !== "totp"
        || !key || !/^[A-Z2-7]+=*$/i.test(key)) {
        setMessage({ text: unavailable });
        return;
      }
      setSetup({ factorId, uri: uri.href, key });
    } catch {
      setMessage({ text: unavailable });
    } finally {
      finish();
    }
  }

  async function verify(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const fields = new FormData(event.currentTarget);
    if (!start("verify")) return;
    const factorId = setup?.factorId ?? pendingFactorId ?? fields.get("factorId");
    const code = fields.get("code");

    try {
      const challenge = await postMfa("challenge", { factorId });
      if (challenge.status !== 201) {
        setMessage(failure(challenge.status, "verify"));
        return;
      }
      const { challengeId } = await challenge.json();
      const verification = await postMfa("verify", { factorId, challengeId, code });
      if (verification.status === 200) {
        window.location.replace("/admin");
        return;
      }
      setMessage(failure(verification.status, "verify"));
      if (codeInput.current) codeInput.current.value = "";
    } catch {
      setMessage({ text: unavailable });
    } finally {
      finish();
    }
  }

  return (
    <section className={styles.form} aria-label="Authenticator verification" aria-busy={Boolean(busy)}>
      {setup ? (
        <>
          <p ref={setupInstructions} tabIndex={-1}>Add TradeCortex to your authenticator app, then enter its six-digit code.</p>
          <a className="button button-outline" href={setup.uri} referrerPolicy="no-referrer">Open authenticator app</a>
          <label className={styles.field}>Setup key<input value={setup.key} readOnly autoComplete="off" spellCheck={false} /></label>
        </>
      ) : canEnrol ? (
        <button className="button button-outline" type="button" disabled={!ready || Boolean(busy)} onClick={enrol}>
          {busy === "enrol" ? "Setting up…" : "Set up authenticator"}
        </button>
      ) : !factors.length && !pendingFactorId ? <Link href="/sign-in">Sign in again to set up your authenticator</Link> : null}

      {factors.length > 0 || setup || pendingFactorId ? (
        <form className={styles.form} method="post" onSubmit={verify}>
          {factors.length > 0 ? (
            <label className={styles.field}>
              Authenticator
              <select name="factorId" disabled={Boolean(busy)}>
                {factors.map(({ id, label }) => <option key={id} value={id}>{label}</option>)}
              </select>
            </label>
          ) : null}
          <label className={styles.field}>
            Six-digit code
            <input ref={codeInput} name="code" type="text" autoComplete="one-time-code" inputMode="numeric"
              minLength={6} maxLength={6} pattern="[0-9]{6}" required />
          </label>
          <button className="button button-primary" type="submit" disabled={!ready || Boolean(busy)}>
            {busy === "verify" ? "Verifying…" : "Verify code"}
          </button>
        </form>
      ) : null}

      <p className={styles.error} role="alert" hidden={!message}>{message?.text}</p>
      {message?.signIn ? <Link href="/sign-in">Sign in</Link> : null}
    </section>
  );
}
