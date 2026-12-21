"use client";

import { useRef, useState } from "react";
import styles from "./home.module.css";

export function AcademyIntroduction({ videoId }: { videoId: string }) {
  const button = useRef<HTMLButtonElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const [playing, setPlaying] = useState(false);

  function openPlayer() {
    dialog.current?.showModal();
    setPlaying(true);
  }

  function closePlayer() {
    setPlaying(false);
    button.current?.focus();
  }

  return (
    <>
      <button ref={button} className="button button-outline" type="button" onClick={openPlayer}>
        Play academy introduction
      </button>
      <dialog className={styles.player} ref={dialog} onClose={closePlayer} aria-labelledby="intro-title">
        <div className={styles.playerHeader}>
          <h2 id="intro-title">Academy introduction</h2>
          <button className="button button-outline" type="button" onClick={() => dialog.current?.close()}>
            Close
          </button>
        </div>
        {playing && (
          <>
            <iframe
              src={`https://www.youtube-nocookie.com/embed/${videoId}?autoplay=1`}
              title="TradeCortex academy introduction video"
              allow="autoplay; encrypted-media; picture-in-picture"
              allowFullScreen
              referrerPolicy="strict-origin-when-cross-origin"
            />
            <a href={`https://www.youtube.com/watch?v=${videoId}`}>Open on YouTube</a>
          </>
        )}
      </dialog>
    </>
  );
}
