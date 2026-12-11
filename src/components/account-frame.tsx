import type { ReactNode } from "react";
import styles from "./account.module.css";

export function AccountFrame({ title, children }: { title: string; children: ReactNode }) {
  return (
    <main className={`container ${styles.area}`} id="main-content" tabIndex={-1}>
      <div className={styles.panel}>
        <h1>{title}</h1>
        {children}
      </div>
    </main>
  );
}
