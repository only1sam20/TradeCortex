"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import { enquiryLimits } from "@/lib/enquiries";
import { useHydrated } from "@/lib/use-hydrated";
import styles from "./enquiry-form.module.css";

const fields = ["name", "email", "message"] as const;
type Field = typeof fields[number];
type FieldErrors = Partial<Record<Field, string>>;

const required: Record<Field, string> = {
  name: "Enter your name.",
  email: "Enter your email address.",
  message: "Enter your question.",
};

const unavailable = "We couldn’t send your enquiry. Try again in a moment.";

export function EnquiryForm() {
  const [errors, setErrors] = useState<FieldErrors>({});
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const [received, setReceived] = useState(false);
  const sending = useRef(false);
  const start = useRef<HTMLInputElement>(null);
  const receipt = useRef<HTMLHeadingElement>(null);
  const ready = useHydrated();

  useEffect(() => {
    function focusEnquiry() {
      if (location.hash === "#enrolment") start.current?.focus({ preventScroll: true });
    }
    focusEnquiry();
    window.addEventListener("hashchange", focusEnquiry);
    return () => window.removeEventListener("hashchange", focusEnquiry);
  }, []);

  useEffect(() => {
    if (received) receipt.current?.focus();
  }, [received]);

  function showFieldErrors(issues: FieldErrors) {
    setErrors(issues);
    const first = fields.find((field) => issues[field]);
    if (first) requestAnimationFrame(() => document.getElementById(`enquiry-${first}`)?.focus());
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (sending.current) return;
    const form = event.currentTarget;
    const values = new FormData(form);
    const body = { name: String(values.get("name") ?? "").trim(),
      email: String(values.get("email") ?? "").trim(), message: String(values.get("message") ?? "").trim() };
    const issues: FieldErrors = {};
    for (const field of fields) {
      if (!body[field]) issues[field] = required[field];
      else if (Array.from(body[field]).length > enquiryLimits[field]) issues[field] = `Use up to ${enquiryLimits[field].toLocaleString("en-GB")} characters.`;
    }
    if (!issues.email && (form.elements.namedItem("email") as HTMLInputElement).validity.typeMismatch) {
      issues.email = "Enter a valid email address.";
    }
    setMessage("");
    showFieldErrors(issues);
    if (Object.keys(issues).length) return;

    sending.current = true;
    setBusy(true);
    try {
      const response = await fetch("/api/v1/enquiries", {
        method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
      });
      const result = await response.json();
      if (response.status === 201 && result.status === "received") {
        setReceived(true);
      } else if (response.status === 422) {
        const rejected: FieldErrors = {};
        for (const issue of result.invalidFields ?? []) {
          if (fields.includes(issue.field) && typeof issue.message === "string") rejected[issue.field as Field] = issue.message;
        }
        showFieldErrors(rejected);
        setMessage("Check your enquiry and try again.");
      } else {
        setMessage(response.status === 429 ? "Too many enquiries have been sent. Try again later." : unavailable);
      }
    } catch {
      setMessage(unavailable);
    } finally {
      sending.current = false;
      setBusy(false);
    }
  }

  if (received) return (
    <div className={styles.panel}>
      <h3 ref={receipt} tabIndex={-1}>Your enquiry has been received.</h3>
      <p>Enrolment is confirmed separately.</p>
    </div>
  );

  return (
    <form className={styles.panel} onSubmit={submit} method="post" noValidate aria-busy={busy || !ready}>
      <p id="enquiry-privacy">Use synthetic details in this test form. TradeCortex uses the name, return email and question to test TC27 enquiry handling.</p>
      <label htmlFor="enquiry-name">Your name</label>
      <input id="enquiry-name" name="name" autoComplete="name" ref={start} required
        aria-invalid={Boolean(errors.name)} aria-describedby={errors.name ? "enquiry-name-error" : undefined} />
      {errors.name && <p id="enquiry-name-error" className={styles.error}>{errors.name}</p>}

      <label htmlFor="enquiry-email">Email address</label>
      <input id="enquiry-email" name="email" type="email" autoComplete="email" required
        aria-invalid={Boolean(errors.email)} aria-describedby={errors.email ? "enquiry-email-error" : undefined} />
      {errors.email && <p id="enquiry-email-error" className={styles.error}>{errors.email}</p>}

      <label htmlFor="enquiry-message">Your question</label>
      <textarea id="enquiry-message" name="message" rows={5} required aria-invalid={Boolean(errors.message)}
        aria-describedby={errors.message ? "enquiry-help enquiry-message-error" : "enquiry-help"} />
      <p id="enquiry-help">Use up to 2,000 characters.</p>
      {errors.message && <p id="enquiry-message-error" className={styles.error}>{errors.message}</p>}

      <p role="alert" hidden={!message} className={styles.error}>{message}</p>
      <button className="button button-gold" type="submit" disabled={busy || !ready} aria-describedby="enquiry-privacy">
        {busy ? "Sending enquiry…" : message === unavailable ? "Retry enquiry" : "Send enquiry"}
      </button>
    </form>
  );
}
