import type { Metadata } from "next";
import Image from "next/image";
import Link from "next/link";
import { readPublicFounder } from "@/lib/server/public-founder";
import styles from "./about.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "About Sam",
  description: "Meet Samuel Adeyemo, the founder and lead tutor of TradeCortex.",
};

export default async function AboutPage() {
  const result = await readPublicFounder();
  const profile = result.data;
  return (
    <main id="main-content" tabIndex={-1}
      className={`container ${styles.page}${profile?.photoPath ? ` ${styles.withPortrait}` : ""}`}>
      <div>
        <h1>Meet {profile?.name ?? "Samuel Adeyemo"}</h1>
        {profile ? (
          <div className={styles.body}>{profile.body}</div>
        ) : (
          <p role="status">{result.problem === "RESOURCE_UNAVAILABLE"
            ? "The founder profile is being prepared."
            : "The founder profile is temporarily unavailable."}</p>
        )}
        <div className={styles.actions}>
          <Link className="button button-outline" href="/tc27">Explore TC27</Link>
        </div>
      </div>
      {profile?.photoPath && (
        <Image className={styles.portrait} src={profile.photoPath} alt={`Portrait of ${profile.name}`}
          width={560} height={700} unoptimized />
      )}
    </main>
  );
}
