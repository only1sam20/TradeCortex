"use client";

import { useRouter } from "next/navigation";
import { useRef, useState, type FormEvent } from "react";
import { useHydrated } from "@/lib/use-hydrated";
import fields from "@/components/account.module.css";
import styles from "../enquiries/inbox.module.css";

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function approvalError(status: number) {
  if (status === 401) return "Sign in again to approve this student.";
  if (status === 403) return "Verify your founder access in the Admin Dashboard.";
  if (status === 404 || status === 409) return "This approval is unavailable. Reload the record and review its current state.";
  if (status === 422) return "Check the applicant details and try again.";
  if (status === 429) return "Too many requests. Try again shortly.";
  return "Couldn’t save the approval. Try again.";
}

export function AdmissionForm({ cohortCode, enquiryId }: { cohortCode: string; enquiryId?: string }) {
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const pending = useRef(false);
  const ready = useHydrated();
  const router = useRouter();

  async function approve(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending.current) return;

    const inputs = new FormData(event.currentTarget);
    const body = enquiryId ? { cohortCode, enquiryId } : {
      cohortCode, name: String(inputs.get("name") ?? "").trim(), email: String(inputs.get("email") ?? "").trim(),
    };
    pending.current = true;
    setBusy(true);
    setError(null);

    try {
      const response = await fetch("/api/v1/admin/enrolments", {
        method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
      });
      if (response.status === 200 || response.status === 201) {
        const result: { id?: unknown } = await response.json();
        if (typeof result.id === "string" && uuid.test(result.id)) {
          router.push(`/admin/students/${result.id}`);
          return;
        }
      }
      setError(approvalError(response.status));
    } catch {
      setError(approvalError(500));
    } finally {
      pending.current = false;
      setBusy(false);
    }
  }

  return (
    <section className={styles.panel} aria-labelledby="admission-heading">
      <h2 id="admission-heading">{enquiryId ? `Approve for ${cohortCode}` : "Direct admission"}</h2>
      <p>{enquiryId ? "Use the contact details on this enquiry to queue a setup invitation." : `Approve a student for ${cohortCode} and queue their setup invitation.`}</p>
      <form className={fields.form} method="post" onSubmit={approve} aria-busy={busy || !ready}>
        {!enquiryId && (
          <>
            <label className={fields.field}>Applicant name<input autoComplete="off" name="name" maxLength={120} required /></label>
            <label className={fields.field}>Applicant email<input autoComplete="off" type="email" name="email" maxLength={254} required /></label>
          </>
        )}
        <button type="submit" className="button button-primary" disabled={busy || !ready}>
          {busy ? "Saving approval…" : "Approve and queue invitation"}
        </button>
      </form>
      {error && <p className={styles.error} role="alert">{error}</p>}
    </section>
  );
}
