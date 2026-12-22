"use client";

import { useRouter } from "next/navigation";
import { useRef, useState, type FormEvent } from "react";
import { useHydrated } from "@/lib/use-hydrated";
import panel from "../enquiries/inbox.module.css";
import formStyles from "../lessons/lesson-editor.module.css";

const uuidPattern = "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}";

function registrationError(status: number) {
  if (status === 401 || status === 403) return "Verify your founder access in the Admin Dashboard and try again.";
  if (status === 404 || status === 422) return "Check the relationship and any linked record IDs.";
  if (status === 409) return "This review already has different eligibility details. Open the Reviews list to check it.";
  if (status === 429) return "Too many requests. Try again shortly.";
  return "The contributor could not be registered. Try again.";
}

export function EligibilityForm() {
  const router = useRouter();
  const ready = useHydrated();
  const recordId = useRef<string>(null);
  const inFlight = useRef(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function register(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (inFlight.current) return;
    inFlight.current = true;
    setBusy(true);
    setError(null);
    try {
      const fields = new FormData(event.currentTarget);
      const relationshipKind = fields.get("relationshipKind");
      const mentorshipEntryId = String(fields.get("mentorshipEntryId") ?? "").trim();
      const enrolmentId = String(fields.get("enrolmentId") ?? "").trim();
      const id = recordId.current ?? crypto.randomUUID();
      recordId.current = id;
      const response = await fetch(`/api/v1/admin/reviews/${id}`, {
        method: "PUT",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ relationshipKind,
          ...(mentorshipEntryId && { mentorshipEntryId }), ...(enrolmentId && { enrolmentId }) }),
      });
      if (response.status !== 200 && response.status !== 201) {
        setError(registrationError(response.status));
        return;
      }
      router.replace(`/admin/reviews/${id}`);
    } catch {
      setError(registrationError(500));
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  return (
    <form className={`${panel.panel} ${formStyles.form}`} onSubmit={register} aria-busy={busy}>
      <fieldset className={formStyles.fields} disabled={!ready || busy}>
        <label>
          Contributor relationship
          <select name="relationshipKind" required defaultValue="">
            <option value="" disabled>Choose a verified relationship</option>
            <option value="prior_mentorship">Prior mentorship</option>
            <option value="personal_guidance">Personal guidance</option>
          </select>
        </label>
        <div className={formStyles.pair}>
          <label>
            Mentorship entry ID (optional)
            <input name="mentorshipEntryId" pattern={uuidPattern} maxLength={36} autoComplete="off" spellCheck={false} />
          </label>
          <label>
            Enrolment ID (optional)
            <input name="enrolmentId" pattern={uuidPattern} maxLength={36} autoComplete="off" spellCheck={false} />
          </label>
        </div>
        <label className={formStyles.checkbox}>
          <input type="checkbox" name="verified" required />
          I verified this person’s mentoring relationship.
        </label>
        <button className="button button-primary" type="submit">{busy ? "Registering…" : "Register contributor"}</button>
      </fieldset>
      {error && <p role="alert" className={panel.error}>{error}</p>}
    </form>
  );
}
