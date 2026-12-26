"use client";

import { createClient } from "@supabase/supabase-js";
import { useRef, useState, type ChangeEvent } from "react";
import styles from "./review-form.module.css";

export type EvidenceState = { id: string; state: "reserved" | "ready" | "rejected" | "purge_due"; reservationExpiresAt: string };
export type EvidenceLimits = { mediaTypes: string[]; maxBytes: number; maxCount: number };
export type BrowserStorage = { url: string; publishableKey: string };

type Grant = { id: string; bucket: string; objectPath: string; uploadToken: string };

export function ReviewAttachments({ initial, limits, storage, disabled, onChange, onBusy }: {
  initial: EvidenceState[];
  limits: EvidenceLimits;
  storage: BrowserStorage | null;
  disabled: boolean;
  onChange: () => void;
  onBusy: (busy: boolean) => void;
}) {
  const [items, setItems] = useState(initial);
  const [selected, setSelected] = useState(() => new Set(initial.filter(({ state }) => state === "ready").map(({ id }) => id)));
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const working = useRef(false);
  const endpoint = (id: string) => `/api/v1/review-submission/evidence/${encodeURIComponent(id)}`;
  const available = storage && limits.mediaTypes.length > 0;
  const activeCount = items.filter(({ state }) => state === "ready" || state === "reserved").length;

  function mark(item: EvidenceState) {
    setItems((current) => current.some(({ id }) => id === item.id)
      ? current.map((entry) => entry.id === item.id ? item : entry) : [...current, item]);
    if (item.state === "ready") setSelected((current) => new Set([...current, item.id]));
    onChange();
  }

  async function request(id: string, method: "PUT" | "POST" | "DELETE", body?: object) {
    return fetch(endpoint(id) + (method === "POST" ? "/verify" : ""), {
      method, mode: "same-origin", redirect: "error", referrerPolicy: "same-origin",
      ...(body ? { headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) } : {}),
    });
  }

  async function verify(id: string) {
    const result = await request(id, "POST");
    if (result.status === 422) {
      setItems((current) => current.map((item) => item.id === id ? { ...item, state: "rejected" } : item));
      setMessage("That image could not be verified. Remove it and choose another image.");
      return;
    }
    if (!result.ok) {
      setMessage(result.status === 410 ? "Open your original invitation again." : "The image is still awaiting verification. Try again shortly.");
      return;
    }
    mark(await result.json() as EvidenceState);
  }

  async function run(action: () => Promise<void>) {
    if (working.current || disabled) return;
    working.current = true;
    setBusy(true);
    onBusy(true);
    setMessage("");
    try { await action(); }
    catch { setMessage("Evidence is temporarily unavailable. Try again shortly."); }
    finally { working.current = false; setBusy(false); onBusy(false); }
  }

  function chooseFile(event: ChangeEvent<HTMLInputElement>) {
    const file = event.currentTarget.files?.[0];
    event.currentTarget.value = "";
    if (!file || !storage) return;
    if (!limits.mediaTypes.includes(file.type) || file.size < 1 || file.size > limits.maxBytes) {
      setMessage("Choose an allowed image type within the file size limit.");
      return;
    }
    void run(async () => {
      const id = crypto.randomUUID();
      const reserved = await request(id, "PUT", { mediaType: file.type, sizeBytes: file.size });
      if (!reserved.ok) {
        setMessage(reserved.status === 410 ? "Open your original invitation again." : "This image could not be reserved. Check the limits and try again.");
        return;
      }
      const grant = await reserved.json() as Grant & { reservationExpiresAt: string };
      if (grant.id !== id || grant.bucket !== "review-evidence") throw new Error("Unexpected evidence grant");
      mark({ id, state: "reserved", reservationExpiresAt: grant.reservationExpiresAt });
      const client = createClient(storage.url, storage.publishableKey, {
        auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
      });
      const { error } = await client.storage.from(grant.bucket).uploadToSignedUrl(grant.objectPath, grant.uploadToken, file,
        { contentType: file.type, upsert: false });
      if (error) { setMessage("Upload could not be confirmed. Try verification or remove this attachment."); return; }
      await verify(id);
    });
  }

  function discard(id: string) {
    void run(async () => {
      const result = await request(id, "DELETE");
      if (!result.ok) { setMessage("The attachment could not be removed. Try again shortly."); return; }
      setItems((current) => current.filter((item) => item.id !== id));
      setSelected((current) => { const next = new Set(current); next.delete(id); return next; });
      onChange();
    });
  }

  if (!available && items.length === 0) return null;
  return (
    <fieldset className={styles.consent} disabled={disabled || busy} aria-busy={busy}>
      <legend>Optional evidence</legend>
      {available && <>
        <p id="review-evidence-help">Remove private details about other people before uploading. Choose up to {limits.maxCount} images of {limits.mediaTypes.join(", ")}, up to {limits.maxBytes.toLocaleString()} bytes each.</p>
        <label htmlFor="review-evidence-file">Choose an image</label>
        <input id="review-evidence-file" type="file" accept={limits.mediaTypes.join(",")} aria-describedby="review-evidence-help"
          disabled={activeCount >= limits.maxCount} onChange={chooseFile} />
      </>}
      {items.length > 0 && (
        <ul className={styles.attachments}>
          {items.map(({ id, state }, index) => (
            <li key={id}>
              <span>Image {index + 1} · {state === "ready" ? "Ready" : state === "reserved" ? "Awaiting verification" : "Unavailable"}</span>
              {state === "ready" && <label className={styles.choice}>
                <input type="checkbox" name="evidenceChoice" value={id} checked={selected.has(id)} onChange={(event) => {
                  const checked = event.target.checked;
                  setSelected((current) => { const next = new Set(current); if (checked) next.add(id); else next.delete(id); return next; });
                  onChange();
                }} />
                <span>Include image {index + 1}</span>
              </label>}
              {available && state === "reserved" && <button className="button button-outline" type="button" onClick={() => void run(() => verify(id))}>Verify image {index + 1}</button>}
              <button className="button button-outline" type="button" onClick={() => discard(id)}>Remove image {index + 1}</button>
            </li>
          ))}
        </ul>
      )}
      {busy && <p role="status">Working on the attachment…</p>}
      {message && <p role="status">{message}</p>}
    </fieldset>
  );
}
