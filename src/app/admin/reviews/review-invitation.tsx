"use client";

import { useRef, useState } from "react";
import { useHydrated } from "@/lib/use-hydrated";
import styles from "../enquiries/inbox.module.css";
import formStyles from "../lessons/lesson-editor.module.css";

type Issued = { shareUrl: string; expiresAt: string };
type Notice = { message: string; refresh?: boolean };
const expiryTime = new Intl.DateTimeFormat("en-GB", {
  dateStyle: "medium", timeStyle: "short", timeZone: "Africa/Lagos",
});

function issueError(status: number): Notice {
  if (status === 401 || status === 403) return { message: "Verify your founder access in the Admin Dashboard and try again." };
  if ([404, 409, 412, 428].includes(status)) return { message: "The review changed. Reload the review before issuing another link.", refresh: true };
  if (status === 429) return { message: "Too many requests. Try again shortly." };
  if (status === 503) return { message: "Contributor invitations are temporarily unavailable." };
  return { message: "Reload the review to check whether a link was issued.", refresh: true };
}

export function ReviewInvitation({ id, initialEtag }: { id: string; initialEtag: string }) {
  const ready = useHydrated();
  const inFlight = useRef(false);
  const shareField = useRef<HTMLTextAreaElement>(null);
  const [etag, setEtag] = useState(initialEtag);
  const [issued, setIssued] = useState<Issued | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [copyMessage, setCopyMessage] = useState("");

  async function issue() {
    if (inFlight.current || notice?.refresh) return;
    inFlight.current = true;
    setBusy(true);
    setNotice(null);
    setCopyMessage("");
    try {
      const response = await fetch(`/api/v1/admin/reviews/${encodeURIComponent(id)}/invitation`, {
        method: "POST", headers: { "If-Match": etag },
      });
      if (response.status !== 201) {
        const error = issueError(response.status);
        if (error.refresh) setIssued(null);
        setNotice(error);
        return;
      }
      setIssued(null);
      const payload = await response.json() as Partial<Issued> & { reviewId?: string };
      const current = response.headers.get("ETag");
      if (!current || payload.reviewId !== id || typeof payload.shareUrl !== "string"
        || typeof payload.expiresAt !== "string" || !Number.isFinite(Date.parse(payload.expiresAt))) {
        setNotice(issueError(500));
        return;
      }
      setEtag(current);
      setIssued({ shareUrl: payload.shareUrl, expiresAt: payload.expiresAt });
    } catch {
      setIssued(null);
      setNotice(issueError(500));
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  async function copy() {
    if (!issued) return;
    try {
      await navigator.clipboard.writeText(issued.shareUrl);
      setCopyMessage("Contributor link copied.");
    } catch {
      shareField.current?.focus();
      shareField.current?.select();
      setCopyMessage("Copy the selected link to share it privately.");
    }
  }

  return (
    <section className={styles.panel} aria-labelledby="review-invitation-heading" aria-busy={busy}>
      <h2 id="review-invitation-heading">Contributor invitation</h2>
      <p>Share the link privately with this contributor. Creating a link replaces any previous invitation for this review.</p>
      <div className={styles.actions}>
        <button className="button button-primary" type="button" disabled={!ready || busy || Boolean(notice?.refresh)}
          onClick={issue}>{busy ? "Creating link…" : issued ? "Replace contributor link" : "Create contributor link"}</button>
      </div>
      {notice && <p className={styles.error} role="alert">{notice.message}</p>}
      {notice?.refresh && <div className={styles.actions}>
        <button className="button button-outline" type="button" onClick={() => window.location.reload()}>Reload review</button>
      </div>}
      {issued && (
        <div className={formStyles.fields}>
          <p role="status">Contributor link ready. Copy it before leaving this page.</p>
          <label>
            Private contributor link
            <textarea ref={shareField} value={issued.shareUrl} readOnly rows={3} spellCheck={false} />
          </label>
          <p>Expires <time dateTime={issued.expiresAt}>{expiryTime.format(new Date(issued.expiresAt))} WAT</time></p>
          <div className={styles.actions}>
            <button className="button button-outline" type="button" onClick={copy} disabled={busy}>Copy link</button>
            <button className="button button-outline" type="button" onClick={() => { setIssued(null); setCopyMessage(""); }} disabled={busy}>Hide link</button>
          </div>
          {copyMessage && <p role="status">{copyMessage}</p>}
        </div>
      )}
    </section>
  );
}
