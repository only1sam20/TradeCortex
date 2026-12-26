"use client";

import { useRouter } from "next/navigation";
import { useRef, useState, useTransition } from "react";
import type { AdminReview, ReviewDecision } from "@/lib/server/admin-reviews";
import { useHydrated } from "@/lib/use-hydrated";
import { ReviewEvidence } from "@/app/reviews/review-evidence";
import styles from "../enquiries/inbox.module.css";

type Action = ReviewDecision["action"];
type Notice = { message: string; error?: true; refresh?: true };

const actions: Record<Action, { label: string; confirm: string; success: string }> = {
  publish: {
    label: "Publish review",
    confirm: "The review text and any selected images will appear publicly on Reviews & Progress. Check authenticity and privacy before confirming.",
    success: "Review published.",
  },
  return_for_edits: {
    label: "Return for edits",
    confirm: "Return this revision for edits. You can then create a new private invitation for the contributor.",
    success: "Review returned for edits.",
  },
  withdraw: {
    label: "Withdraw review",
    confirm: "Remove this review from public view while retaining the recorded consent.",
    success: "Review withdrawn.",
  },
  record_consent_withdrawal: {
    label: "Record consent withdrawal",
    confirm: "Record that the contributor withdrew consent for this revision and remove any publication.",
    success: "Consent withdrawal recorded.",
  },
};

function moderationError(status: number, code?: string): Notice {
  if (code === "CONSENT_REQUIRED") return { message: "A contributor must give current publication consent before you can publish this review.", error: true, refresh: true };
  if (code === "EVIDENCE_NOT_READY") return { message: "One or more selected evidence items are unavailable for publication.", error: true };
  if (status === 401 || status === 403) return { message: "Verify your founder access in the Admin Dashboard and try again.", error: true };
  if ([404, 409, 412, 428].includes(status)) return { message: "The review changed. Reload for its current status before continuing.", error: true, refresh: true };
  if (status === 429) return { message: "Too many requests. Try again shortly.", error: true };
  if (status === 503) return { message: "Review moderation is temporarily unavailable.", error: true };
  return { message: "Reload the review to confirm its saved status.", error: true, refresh: true };
}

export function ReviewModeration({ id, state, revisionId, etag, hasConsent, displayName, evidence }: {
  id: string;
  state: AdminReview["state"];
  revisionId: string;
  etag: string;
  hasConsent: boolean;
  displayName: string;
  evidence: NonNullable<AdminReview["latestSubmission"]>["evidence"];
}) {
  const router = useRouter();
  const ready = useHydrated();
  const inFlight = useRef(false);
  const [confirmation, setConfirmation] = useState<Action | null>(null);
  const [selection, setSelection] = useState<string[]>([]);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [busy, setBusy] = useState(false);
  const [refreshing, refresh] = useTransition();
  const disabled = !ready || busy || refreshing || Boolean(notice?.refresh);

  function choose(action: Action) {
    setNotice(null);
    setConfirmation(action);
  }

  async function commit(action: Action) {
    if (disabled || inFlight.current) return;
    inFlight.current = true;
    setBusy(true);
    setNotice(null);
    try {
      const approvedEvidenceIds = evidence.filter(({ id }) => selection.includes(id)).map(({ id }) => id);
      const decision: ReviewDecision = action === "publish" ? { action, revisionId, approvedEvidenceIds } : { action, revisionId };
      const response = await fetch(`/api/v1/admin/reviews/${encodeURIComponent(id)}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json", "If-Match": etag },
        body: JSON.stringify(decision),
      });
      if (response.status !== 200) {
        const problem = await response.json().catch(() => null) as { code?: string } | null;
        setNotice(moderationError(response.status, problem?.code));
        return;
      }
      setConfirmation(null);
      setNotice({ message: actions[action].success });
      refresh(() => router.refresh());
    } catch {
      setNotice(moderationError(500));
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  const allowWithdrawal = hasConsent && state !== "invited";
  const canAct = state === "pending" || state === "published" || allowWithdrawal;
  if (!canAct && !notice && !evidence.length) return null;

  return (
    <section className={styles.panel} aria-labelledby="review-moderation-heading" aria-busy={busy || refreshing}>
      <h2 id="review-moderation-heading">Moderation</h2>
      {evidence.length > 0 && (
        <fieldset className={styles.panel} disabled={Boolean(confirmation) || busy || refreshing}>
          <legend>Private evidence</legend>
          {state === "pending" && hasConsent && <p>Open each image before selecting it for publication.</p>}
          <ul>
            {evidence.map((image, index) => (
              <li key={image.id}>
                <ReviewEvidence id={image.id} path={image.previewPath} displayName={displayName}
                  position={index + 1} total={evidence.length} />
                {state === "pending" && hasConsent && (
                  <label>
                    <input type="checkbox" checked={selection.includes(image.id)} onChange={(event) => {
                      const checked = event.target.checked;
                      setSelection((current) => checked ? [...current, image.id] : current.filter((id) => id !== image.id));
                    }} />{" "}Publish image {index + 1}
                  </label>
                )}
                {image.approved && <span> Approved for publication</span>}
              </li>
            ))}
          </ul>
        </fieldset>
      )}
      {state === "pending" && !hasConsent && (
        <p>A contributor must give publication consent before this review can be published.</p>
      )}
      {canAct && (confirmation ? (
        <>
          <p role="status">{actions[confirmation].confirm}</p>
          <div className={styles.actions}>
            <button className="button button-primary" type="button" onClick={() => commit(confirmation)} disabled={disabled}>
              {busy ? "Saving…" : `Confirm ${actions[confirmation].label.toLowerCase()}`}
            </button>
            <button className="button button-outline" type="button" onClick={() => setConfirmation(null)} disabled={busy || refreshing}>Cancel</button>
          </div>
        </>
      ) : (
        <div className={styles.actions}>
          {state === "pending" && hasConsent && (
            <button className="button button-primary" type="button" onClick={() => choose("publish")} disabled={disabled}>{actions.publish.label}</button>
          )}
          {state === "pending" && (
            <button className="button button-outline" type="button" onClick={() => choose("return_for_edits")} disabled={disabled}>{actions.return_for_edits.label}</button>
          )}
          {state === "published" && (
            <button className="button button-outline" type="button" onClick={() => choose("withdraw")} disabled={disabled}>{actions.withdraw.label}</button>
          )}
          {allowWithdrawal && (
            <button className="button button-outline" type="button" onClick={() => choose("record_consent_withdrawal")} disabled={disabled}>
              {actions.record_consent_withdrawal.label}
            </button>
          )}
        </div>
      ))}
      {notice?.error && <p className={styles.error} role="alert">{notice.message}</p>}
      {notice && !notice.error && <p role="status">{notice.message}</p>}
      {notice?.refresh && <div className={styles.actions}>
        <button className="button button-outline" type="button" onClick={() => window.location.reload()}>Reload review</button>
      </div>}
    </section>
  );
}
