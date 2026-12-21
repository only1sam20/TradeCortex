"use client";

import { useRef, useState, type FormEvent } from "react";
import type { CommunityEntitlement } from "@/lib/server/student-community";
import { useHydrated } from "@/lib/use-hydrated";
import { readWatDateTime } from "@/lib/wat";
import fields from "@/components/account.module.css";
import styles from "../../enquiries/inbox.module.css";

const wat = new Intl.DateTimeFormat("en-GB", { timeZone: "Africa/Lagos", dateStyle: "medium", timeStyle: "short" });

function CommunityTime({ timestamp }: { timestamp: string }) {
  return <time dateTime={timestamp}>{wat.format(new Date(timestamp))} WAT</time>;
}

const failures: Record<string, string> = {
  ACCESS_DENIED: "Verify your founder access before granting eligibility.",
  SIGN_IN_REQUIRED: "Sign in and verify your founder access before granting eligibility.",
  STATE_CONFLICT: "This eligibility time conflicts with the recorded grant or the profile is not approved.",
  VALIDATION_FAILED: "Enter a valid eligibility date and time in WAT.",
  RATE_LIMITED: "Too many requests. Try again shortly.",
};

export function CommunityGrant({ profileId }: { profileId: string }) {
  const hydrated = useHydrated();
  const submitting = useRef(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [grant, setGrant] = useState<CommunityEntitlement | null>(null);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!hydrated || submitting.current) return;
    const input = new FormData(event.currentTarget).get("eligibleAt");
    const eligibleAt = typeof input === "string" ? readWatDateTime(input) : null;
    if (!eligibleAt) {
      setError(failures.VALIDATION_FAILED);
      return;
    }
    submitting.current = true;
    setBusy(true);
    setError("");
    try {
      const response = await fetch(`/api/v1/admin/community/entitlements/${encodeURIComponent(profileId)}`, {
        method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ eligibleAt }),
      });
      if (!response.ok) {
        const issue: { code?: string } = await response.json().catch(() => ({}));
        setError(failures[issue.code ?? ""] ?? "Community eligibility could not be saved. Try again shortly.");
        return;
      }
      setGrant(await response.json() as CommunityEntitlement);
    } catch {
      setError("Community eligibility could not be saved. Try again shortly.");
    } finally {
      submitting.current = false;
      setBusy(false);
    }
  }

  return (
    <section className={styles.panel} aria-labelledby="community-eligibility-heading">
      <h2 id="community-eligibility-heading">Lifetime community</h2>
      <p>Set when this student can open the General mentees’ group invitation.</p>
      <form className={fields.form} onSubmit={submit} aria-busy={busy}>
        <label className={fields.field}>Eligible from (WAT)
          <input name="eligibleAt" type="datetime-local" required disabled={busy} />
        </label>
        <button type="submit" className="button button-outline" disabled={!hydrated || busy}>Grant community access</button>
      </form>
      {error && <p role="alert" className={styles.error}>{error}</p>}
      {grant && (
        <div role="status">
          <p>Eligibility recorded from <CommunityTime timestamp={grant.eligibleAt} />.</p>
          {grant.inviteIssuedAt && <p>Invitation first issued <CommunityTime timestamp={grant.inviteIssuedAt} />.</p>}
        </div>
      )}
    </section>
  );
}
