"use client";

import { useState, type FormEvent } from "react";
import { useHydrated } from "@/lib/use-hydrated";
import styles from "./account.module.css";

const unavailable = "The account service is temporarily unavailable. Try again shortly.";

export function SignInForm() {
  const ready = useHydrated();
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  async function signIn(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!ready || busy) return;
    const fields = new FormData(event.currentTarget);
    setBusy(true);
    setMessage("");

    try {
      const response = await fetch("/api/v1/auth/sign-in", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: String(fields.get("email") ?? "").trim(), password: fields.get("password") }),
      });
      if (response.ok) {
        const { actor } = await response.json();
        window.location.replace(actor === "founder_admin" ? "/admin" : "/student");
        return;
      }
      const messages: Record<number, string> = {
        401: "Email or password is incorrect.",
        422: "Enter a valid email address and password.",
        429: "Too many attempts. Try again shortly.",
      };
      setMessage(messages[response.status] ?? unavailable);
    } catch {
      setMessage(unavailable);
    }
    setBusy(false);
  }

  return (
    <form className={styles.form} onSubmit={signIn} method="post" aria-busy={busy || !ready}>
      <label className={styles.field}>
        Email address
        <input name="email" type="email" autoComplete="username" maxLength={254} required />
      </label>
      <label className={styles.field}>
        Password
        <input name="password" type="password" autoComplete="current-password" maxLength={256} required />
      </label>
      <p className={styles.error} role="alert" hidden={!message}>{message}</p>
      <button className="button button-primary" type="submit" disabled={busy || !ready}>
        {busy ? "Signing in…" : "Sign in"}
      </button>
    </form>
  );
}

export function SignOutButton() {
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  async function signOut(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    setBusy(true);
    setMessage("");

    try {
      const response = await fetch("/api/v1/auth/sign-out", { method: "POST" });
      if (response.status === 204) {
        window.location.replace("/sign-in");
        return;
      }
    } catch {
      // Use the same visible status for a network failure.
    }
    setMessage("Unable to sign out. Try again shortly.");
    setBusy(false);
  }

  return (
    <form className={styles.form} onSubmit={signOut} method="post" aria-busy={busy}>
      <p className={styles.error} role="alert" hidden={!message}>{message}</p>
      <button className="button button-outline" type="submit" disabled={busy}>
        {busy ? "Signing out…" : "Sign out"}
      </button>
    </form>
  );
}
