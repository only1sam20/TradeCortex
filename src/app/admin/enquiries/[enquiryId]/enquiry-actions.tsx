"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { enquiryStateLabels, type EnquiryState } from "@/lib/enquiries";
import { useHydrated } from "@/lib/use-hydrated";
import styles from "../inbox.module.css";

type Action = "reviewed" | "closed";
type Notice = { text: string; recovery?: "reload" | "dashboard" | "sign-in"; error?: true };

function failureNotice(status: number): Notice {
  if (status === 409 || status === 412 || status === 428) {
    return { text: "The enquiry changed. Reload the enquiry before continuing.", recovery: "reload", error: true };
  }
  if (status === 401) return { text: "Sign in to continue.", recovery: "sign-in", error: true };
  if (status === 403) return { text: "Verify your founder access to continue.", recovery: "dashboard", error: true };
  if (status === 404) return { text: "This enquiry is unavailable. Reload to check again.", recovery: "reload", error: true };
  if (status === 429) return { text: "Too many requests. Try again shortly.", error: true };
  return { text: "Couldn’t save the enquiry. Try again.", error: true };
}

export function EnquiryActions({ id, initialState, initialEtag }: {
  id: string;
  initialState: EnquiryState;
  initialEtag: string;
}) {
  const [current, setCurrent] = useState({ state: initialState, etag: initialEtag });
  const [pending, setPending] = useState<Action | null>(null);
  const [notice, setNotice] = useState<Notice | null>(null);
  const saving = useRef(false);
  const savedStatus = useRef<HTMLParagraphElement>(null);
  const ready = useHydrated();

  useEffect(() => {
    if (notice && !notice.error) savedStatus.current?.focus();
  }, [notice]);

  async function update(state: Action) {
    if (saving.current || notice?.recovery) return;
    saving.current = true;
    setPending(state);
    setNotice(null);

    try {
      const response = await fetch(`/api/v1/admin/enquiries/${encodeURIComponent(id)}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json", "If-Match": current.etag },
        body: JSON.stringify({ state }),
      });
      if (!response.ok) {
        setNotice(failureNotice(response.status));
        return;
      }
      const saved: { id?: string; state?: string } | null = await response.json().catch(() => null);
      const etag = response.headers.get("ETag");
      if (!etag || saved?.id !== id || saved.state !== state) {
        setNotice({ text: "Reload the enquiry to confirm its saved status.", recovery: "reload", error: true });
        return;
      }
      setCurrent({ etag, state });
      setNotice({ text: state === "reviewed" ? "Enquiry marked reviewed." : "Enquiry closed." });
    } catch {
      setNotice(failureNotice(500));
    } finally {
      saving.current = false;
      setPending(null);
    }
  }

  const busy = pending !== null;
  const disabled = !ready || busy || Boolean(notice?.recovery);
  return (
    <section className={styles.panel} aria-labelledby="enquiry-status">
      <h2 id="enquiry-status">Enquiry status</h2>
      <span className={styles.state}>{enquiryStateLabels[current.state]}</span>
      {current.state !== "closed" && (
        <div className={styles.actions} aria-busy={busy || !ready}>
          {current.state === "new" && (
            <button className="button button-primary" type="button" disabled={disabled} onClick={() => update("reviewed")}>
              {pending === "reviewed" ? "Saving…" : "Mark reviewed"}
            </button>
          )}
          <button className="button button-outline" type="button" disabled={disabled} onClick={() => update("closed")}>
            {pending === "closed" ? "Closing…" : "Close enquiry"}
          </button>
        </div>
      )}
      {notice?.error && <p className={styles.error} role="alert">{notice.text}</p>}
      {notice && !notice.error && <p ref={savedStatus} tabIndex={-1} role="status">{notice.text}</p>}
      {notice?.recovery === "reload" && (
        <div className={styles.actions}>
          <button className="button button-outline" type="button" onClick={() => window.location.reload()}>Reload enquiry</button>
        </div>
      )}
      {notice?.recovery === "dashboard" && <Link href="/admin" prefetch={false}>Open Admin Dashboard</Link>}
      {notice?.recovery === "sign-in" && <Link href="/sign-in" prefetch={false}>Sign in</Link>}
    </section>
  );
}
