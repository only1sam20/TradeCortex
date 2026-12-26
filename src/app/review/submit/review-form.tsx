"use client";

import { useRouter } from "next/navigation";
import { useEffect, useRef, useState, type FormEvent } from "react";
import account from "@/components/account.module.css";
import { ReviewAttachments, type BrowserStorage, type EvidenceLimits, type EvidenceState } from "./review-attachments";
import styles from "./review-form.module.css";

type Notice = { version: string; notice: string };
type FormState = { kind: "checking" } | { kind: "unavailable" } | { kind: "try_later" }
  | { kind: "ready"; version: string; limits: EvidenceLimits; evidence: EvidenceState[] }
  | { kind: "refreshing_notice" } | { kind: "refresh_notice" };
type FieldErrors = { displayName?: string; feedback?: string };

function post(path: string, body: object) {
  return fetch(path, {
    method: "POST", mode: "same-origin", redirect: "error", referrerPolicy: "same-origin",
    headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
  });
}

async function readForm(token?: string): Promise<FormState> {
  try {
    const response = token === undefined
      ? await fetch("/api/v1/review-submission", { cache: "no-store", mode: "same-origin", redirect: "error" })
      : await post("/api/v1/review-invitations/prepare", { token });
    if (response.status === 429 || response.status >= 500) return { kind: "try_later" };
    if (!response.ok) return { kind: "unavailable" };
    const result = await response.json() as { consentNoticeVersion?: string; evidenceLimits?: EvidenceLimits; evidence?: EvidenceState[] };
    if (typeof result?.consentNoticeVersion === "string" && result.consentNoticeVersion.length > 0
      && Array.isArray(result.evidenceLimits?.mediaTypes) && Array.isArray(result.evidence)) {
      return { kind: "ready", version: result.consentNoticeVersion, limits: result.evidenceLimits, evidence: result.evidence };
    }
  } catch {
    return { kind: "try_later" };
  }
  return { kind: "try_later" };
}

const serviceUnavailable = "Review submission is temporarily unavailable. Try again shortly.";

export function ReviewForm({ notice, storage }: { notice: Notice | null; storage: BrowserStorage | null }) {
  const router = useRouter();
  const [form, setForm] = useState<FormState>({ kind: "checking" });
  const [displayName, setDisplayName] = useState("");
  const [feedback, setFeedback] = useState("");
  const [consent, setConsent] = useState(false);
  const [errors, setErrors] = useState<FieldErrors>({});
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const [attachmentsBusy, setAttachmentsBusy] = useState(false);
  const [attachmentsRevision, setAttachmentsRevision] = useState(0);
  const [received, setReceived] = useState(false);
  const [noticeChanged, setNoticeChanged] = useState(false);
  const attempted = useRef(false);
  const sending = useRef(false);
  const nameInput = useRef<HTMLInputElement>(null);
  const feedbackInput = useRef<HTMLTextAreaElement>(null);
  const receipt = useRef<HTMLHeadingElement>(null);

  useEffect(() => {
    if (attempted.current) return;
    attempted.current = true;
    const tokens = new URLSearchParams(window.location.hash.slice(1)).getAll("token");
    if (window.location.hash) {
      window.history.replaceState(window.history.state, "", `${window.location.pathname}${window.location.search}`);
    }
    if (!notice) return;
    const token = tokens[0];
    if (tokens.length > 1 || (token !== undefined && (token.length < 20 || token.length > 512))) {
      void Promise.resolve({ kind: "unavailable" } as const).then(setForm);
      return;
    }
    void readForm(token).then(setForm);
  }, [notice]);

  useEffect(() => {
    if (received) receipt.current?.focus();
  }, [received]);

  async function refreshNotice() {
    setConsent(false);
    setNoticeChanged(true);
    setForm({ kind: "refreshing_notice" });
    const next = await readForm();
    if (next.kind === "try_later") {
      setMessage(serviceUnavailable);
      setForm({ kind: "refresh_notice" });
      return;
    }
    setMessage("");
    setForm(next);
    router.refresh();
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (sending.current || attachmentsBusy || form.kind !== "ready" || form.version !== notice?.version) return;

    const name = displayName.trim();
    const text = feedback.trim();
    const issues: FieldErrors = {};
    if (!name) issues.displayName = "Enter the display name you want to use.";
    else if ([...name].length > 100) issues.displayName = "Use up to 100 characters.";
    if (!text) issues.feedback = "Enter your feedback.";
    else if ([...text].length > 6000) issues.feedback = "Use up to 6,000 characters.";
    setErrors(issues);
    setMessage("");
    if (issues.displayName || issues.feedback) {
      requestAnimationFrame(() => (issues.displayName ? nameInput : feedbackInput).current?.focus());
      return;
    }

    sending.current = true;
    setBusy(true);
    const evidenceIds = new FormData(event.currentTarget).getAll("evidenceChoice");
    try {
      const response = await post("/api/v1/review-submission/submit", {
        displayName: name, feedback: text, evidenceIds,
        consent: { granted: consent, noticeVersion: form.version },
      });
      const result = await response.json().catch(() => null);
      if (response.status === 200 && result?.status === "pending" && typeof result.submittedAt === "string") {
        setReceived(true);
      } else if (response.status === 410) {
        setForm({ kind: "unavailable" });
      } else if (response.status === 409 && result?.code === "CONSENT_NOTICE_CHANGED") {
        await refreshNotice();
      } else if (response.status === 409 && result?.code === "EVIDENCE_NOT_READY") {
        const current = await readForm();
        setConsent(false);
        setAttachmentsRevision((version) => version + 1);
        setForm(current);
        setMessage("Check which images are ready and choose again.");
      } else if (response.status === 422) {
        setMessage("Check your display name and feedback, then try again.");
      } else {
        setMessage(response.status === 429 ? "Too many attempts. Try again shortly." : serviceUnavailable);
      }
    } catch {
      setMessage(serviceUnavailable);
    } finally {
      sending.current = false;
      setBusy(false);
    }
  }

  if (received) return <>
    <h2 ref={receipt} tabIndex={-1}>Your review was submitted for moderation.</h2>
    {!consent && <p>Your feedback will stay private.</p>}
  </>;
  if (!notice) return <p role="status">{serviceUnavailable}</p>;
  if (form.kind === "checking") return <p role="status">Checking your invitation…</p>;
  if (form.kind === "unavailable") return <p role="status">This invitation is unavailable. Ask Sam for a new invitation.</p>;
  if (form.kind === "try_later") return <p role="status">Open your original invitation link again in a moment.</p>;
  if (form.kind === "refreshing_notice") return <p role="status">Refreshing the consent notice…</p>;
  if (form.kind === "refresh_notice" || form.version !== notice.version) return <>
    <p role="status">The consent notice has changed. Refresh it to continue.</p>
    <button className="button button-outline" type="button" onClick={() => void refreshNotice()}>
      Refresh consent notice
    </button>
    {message && <p role="alert" className={styles.error}>{message}</p>}
  </>;

  return (
    <form className={account.form} onSubmit={submit} method="post" noValidate aria-busy={busy}>
      <p>Your review may appear on Reviews &amp; Progress if you consent and Sam approves it.</p>
      <div className={account.field}>
        <label htmlFor="review-display-name">Public display name</label>
        <input id="review-display-name" name="displayName" value={displayName} ref={nameInput} required
          autoComplete="off" disabled={busy} aria-invalid={Boolean(errors.displayName)}
          aria-describedby={errors.displayName ? "review-name-error" : undefined}
          onChange={(event) => setDisplayName(event.target.value)} />
        {errors.displayName && <p id="review-name-error" className={styles.error}>{errors.displayName}</p>}
      </div>

      <div className={account.field}>
        <label htmlFor="review-feedback">Your feedback</label>
        <p id="review-feedback-help" className={styles.help}>Tell us about your experience and what changed in your practice. Use up to 6,000 characters.</p>
        <textarea id="review-feedback" name="feedback" className={styles.feedback} value={feedback} ref={feedbackInput} rows={7} required
          autoComplete="off" disabled={busy} aria-invalid={Boolean(errors.feedback)}
          aria-describedby={errors.feedback ? "review-feedback-help review-feedback-error" : "review-feedback-help"}
          onChange={(event) => setFeedback(event.target.value)} />
        {errors.feedback && <p id="review-feedback-error" className={styles.error}>{errors.feedback}</p>}
      </div>

      <ReviewAttachments key={attachmentsRevision} initial={form.evidence} limits={form.limits} storage={storage}
        disabled={busy} onChange={() => setConsent(false)} onBusy={setAttachmentsBusy} />

      <fieldset className={styles.consent} disabled={busy || attachmentsBusy}>
        <legend>Publication consent</legend>
        {noticeChanged && <p role="status">The notice has changed. Read it and make your choice again.</p>}
        <p id="review-consent-notice" className={styles.notice}>{notice.notice}</p>
        <label className={styles.choice}>
          <input type="checkbox" name="publicationConsent" checked={consent} aria-describedby="review-consent-notice"
            onChange={(event) => setConsent(event.target.checked)} />
          <span>I agree to publish my display name, feedback and selected images if Sam approves them.</span>
        </label>
      </fieldset>

      <p role="alert" hidden={!message} className={styles.error}>{message}</p>
      <button className="button button-primary" type="submit" disabled={busy || attachmentsBusy}>
        {busy ? "Submitting review…" : "Submit review"}
      </button>
    </form>
  );
}
