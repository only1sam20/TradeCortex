"use client";

import Image from "next/image";
import { useEffect, useRef, useState } from "react";
import styles from "./reviews.module.css";

type EvidenceState = { state: "closed" | "loading" | "unavailable" } | { state: "ready"; imageUrl: string };

export function ReviewEvidence({ id, path, displayName, position, total }: {
  id: string;
  path: string;
  displayName: string;
  position: number;
  total: number;
}) {
  const trigger = useRef<HTMLButtonElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const request = useRef<AbortController>(null);
  const imageUrl = useRef<string>(null);
  const [evidence, setEvidence] = useState<EvidenceState>({ state: "closed" });
  const label = total === 1 ? "View evidence" : `View evidence ${position}`;

  useEffect(() => () => {
    request.current?.abort();
    if (imageUrl.current) URL.revokeObjectURL(imageUrl.current);
  }, []);

  async function showEvidence() {
    request.current?.abort();
    if (imageUrl.current) URL.revokeObjectURL(imageUrl.current);
    imageUrl.current = null;
    const controller = new AbortController();
    request.current = controller;
    dialog.current?.showModal();
    setEvidence({ state: "loading" });
    try {
      const response = await fetch(path, { cache: "no-store", redirect: "error", signal: controller.signal });
      if (!response.ok) throw new Error("Evidence unavailable");
      const image = await response.blob();
      if (controller.signal.aborted) return;
      imageUrl.current = URL.createObjectURL(image);
      setEvidence({ state: "ready", imageUrl: imageUrl.current });
    } catch {
      if (!controller.signal.aborted) setEvidence({ state: "unavailable" });
    }
  }

  function closeEvidence() {
    if (dialog.current?.open) return;
    request.current?.abort();
    if (imageUrl.current) URL.revokeObjectURL(imageUrl.current);
    imageUrl.current = null;
    setEvidence({ state: "closed" });
    trigger.current?.focus();
  }

  return (
    <>
      <button className="button button-outline" type="button" aria-label={`${label} for ${displayName}`}
        ref={trigger} onClick={showEvidence}>{label}</button>
      <dialog className={styles.evidenceDialog} ref={dialog} aria-labelledby={`evidence-${id}`} onClose={closeEvidence}>
        <div className={styles.evidenceHeader}>
          <h3 id={`evidence-${id}`}>Evidence from {displayName}</h3>
          <button className="button button-outline" type="button" onClick={() => dialog.current?.close()}>Close</button>
        </div>
        {evidence.state === "loading" && <p role="status">Loading evidence.</p>}
        {evidence.state === "unavailable" && <p role="status">Evidence unavailable.</p>}
        {evidence.state === "ready" && (
          <Image src={evidence.imageUrl} unoptimized width={960} height={720} alt={`Evidence shared by ${displayName}`}
            onError={() => setEvidence({ state: "unavailable" })} />
        )}
      </dialog>
    </>
  );
}
