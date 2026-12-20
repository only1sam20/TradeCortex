"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { deliveryLabels, deliveryStates } from "@/lib/enrolments";
import type { AdminEnrolment } from "@/lib/server/admissions";
import { useHydrated } from "@/lib/use-hydrated";
import styles from "../../enquiries/inbox.module.css";

type Invitation = NonNullable<AdminEnrolment["invitation"]>;
type Recovery = "retry_delivery" | "replace";
type Notice = { text: string; error?: true; recovery?: "refresh" | "sign-in" | "dashboard" };

const expiryTime = new Intl.DateTimeFormat("en-GB", {
  dateStyle: "medium", timeStyle: "short", timeZone: "Africa/Lagos",
});

function recoverError(status: number, code?: string): Notice {
  if (code === "REPLACEMENT_REQUIRED") return { text: "Replace this invitation to queue a new setup link.", error: true };
  if (status === 401) return { text: "Sign in again to manage this invitation.", error: true, recovery: "sign-in" };
  if (status === 403) return { text: "Verify your founder access to manage this invitation.", error: true, recovery: "dashboard" };
  if (status === 404 || status === 409 || status === 412 || status === 428) {
    return { text: "The invitation or enrolment changed. Refresh its current status before continuing.", error: true, recovery: "refresh" };
  }
  if (status === 429) return { text: "Too many requests. Try again shortly.", error: true };
  return { text: "Couldn’t queue the invitation. Try again.", error: true };
}

function isQueuedInvitation(value: unknown): value is Invitation {
  if (!value || typeof value !== "object") return false;
  const candidate = value as Partial<Invitation>;
  return typeof candidate.generation === "number" && Number.isInteger(candidate.generation) && candidate.generation > 0
    && typeof candidate.state === "string" && deliveryStates.includes(candidate.state)
    && candidate.state === "queued" && typeof candidate.expiresAt === "string" && Number.isFinite(Date.parse(candidate.expiresAt));
}

export function InvitationActions({ id, eligible, initialInvitation, initialEtag }: {
  id: string; eligible: boolean; initialInvitation: Invitation | null; initialEtag: string;
}) {
  const [entry, setEntry] = useState({ invitation: initialInvitation, etag: initialEtag });
  const [busy, setBusy] = useState<Recovery | null>(null);
  const [confirmReplace, setConfirmReplace] = useState(false);
  const [retryNeedsReplacement, setRetryNeedsReplacement] = useState(false);
  const [notice, setNotice] = useState<Notice | null>(null);
  const inFlight = useRef(false);
  const announced = useRef<HTMLParagraphElement>(null);
  const ready = useHydrated();

  useEffect(() => {
    if (notice && !notice.error) announced.current?.focus();
  }, [notice]);

  async function recover(action: Recovery) {
    if (inFlight.current || notice?.recovery) return;
    inFlight.current = true;
    setBusy(action);
    setNotice(null);

    try {
      const response = await fetch(`/api/v1/admin/enrolments/${encodeURIComponent(id)}/invitation`, {
        method: "POST", headers: { "Content-Type": "application/json", "If-Match": entry.etag },
        body: JSON.stringify({ action }),
      });
      const payload: { id?: string; invitation?: unknown; code?: string } | null = await response.json().catch(() => null);
      if (response.status !== 202) {
        if (payload?.code === "REPLACEMENT_REQUIRED") setRetryNeedsReplacement(true);
        setNotice(recoverError(response.status, payload?.code));
        return;
      }
      const etag = response.headers.get("ETag");
      if (!etag || payload?.id !== id || !isQueuedInvitation(payload.invitation)) {
        setNotice({ text: "Refresh the enrolment to confirm its saved invitation status.", error: true, recovery: "refresh" });
        return;
      }
      setEntry({ etag, invitation: payload.invitation });
      setRetryNeedsReplacement(false);
      setConfirmReplace(false);
      setNotice({ text: action === "replace" ? "Replacement invitation queued." : "Invitation delivery queued for retry." });
    } catch {
      setNotice(recoverError(500));
    } finally {
      inFlight.current = false;
      setBusy(null);
    }
  }

  const invitation = entry.invitation;
  const canRetry = !retryNeedsReplacement && (invitation?.state === "failed" || invitation?.state === "uncertain");
  const disabled = !ready || Boolean(busy || notice?.recovery);
  return (
    <section className={styles.panel} aria-labelledby="student-invitation-heading">
      <h2 id="student-invitation-heading">Setup invitation</h2>
      {invitation ? (
        <dl className={styles.meta}>
          <div><dt>Delivery status</dt><dd>{deliveryLabels[invitation.state]}</dd></div>
          <div><dt>Link expires</dt><dd><time dateTime={invitation.expiresAt}>{expiryTime.format(new Date(invitation.expiresAt))} WAT</time></dd></div>
          <div><dt>Invitation version</dt><dd>{invitation.generation}</dd></div>
        </dl>
      ) : <p>No setup invitation is recorded.</p>}

      {eligible && (
        <div className={styles.actions} aria-busy={!ready || Boolean(busy)}>
          {canRetry && !confirmReplace && (
            <button type="button" className="button button-primary" onClick={() => recover("retry_delivery")} disabled={disabled}>
              {busy === "retry_delivery" ? "Queuing retry…" : "Retry send"}
            </button>
          )}
          {!confirmReplace && (
            <button type="button" className="button button-outline" onClick={() => { setNotice(null); setConfirmReplace(true); }} disabled={disabled}>
              {invitation ? "Replace invitation" : "Queue setup invitation"}
            </button>
          )}
        </div>
      )}

      {eligible && confirmReplace && (
        <>
          <p>{invitation ? "The previous setup link expires immediately when you queue a replacement." : "Queue a new setup invitation for this student."}</p>
          <div className={styles.actions} aria-busy={Boolean(busy)}>
            <button type="button" className="button button-primary" onClick={() => recover("replace")} disabled={disabled}>
              {busy === "replace" ? "Queuing invitation…" : invitation ? "Queue replacement" : "Queue invitation"}
            </button>
            <button type="button" className="button button-outline" onClick={() => setConfirmReplace(false)} disabled={Boolean(busy)}>Cancel</button>
          </div>
        </>
      )}

      {notice?.error && <p className={styles.error} role="alert">{notice.text}</p>}
      {notice && !notice.error && <p ref={announced} tabIndex={-1} role="status">{notice.text}</p>}
      {(eligible || notice?.recovery === "refresh") && (
        <div className={styles.actions}>
          <button type="button" className="button button-outline" onClick={() => window.location.reload()} disabled={!ready || Boolean(busy)}>
            Refresh delivery status
          </button>
        </div>
      )}
      {notice?.recovery === "dashboard" && <Link href="/admin" prefetch={false}>Open Admin Dashboard</Link>}
      {notice?.recovery === "sign-in" && <Link href="/sign-in">Sign in</Link>}
    </section>
  );
}
