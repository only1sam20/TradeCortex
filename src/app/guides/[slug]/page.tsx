import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { readPublicGuide } from "@/lib/server/public-guides";
import styles from "../guides.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "Trading guide" };

export default async function GuidePage({ params }: PageProps<"/guides/[slug]">) {
  const result = await readPublicGuide((await params).slug);
  if (result.problem === "RESOURCE_UNAVAILABLE") notFound();

  return (
    <main className={`container ${styles.page}`} id="main-content" tabIndex={-1}>
      <Link href="/guides" className={styles.back} prefetch={false}>Back to guides</Link>
      {result.problem ? (
        <>
          <h1>Trading guide</h1>
          <p role="status">This guide is temporarily unavailable. Please try again later.</p>
        </>
      ) : (
        <article>
          <h1>{result.data.title}</h1>
          <div className={styles.body}>{result.data.body}</div>
          {result.data.youtubeUrl && (
            <a className={`button button-outline ${styles.tutorial}`} href={result.data.youtubeUrl} rel="noreferrer">
              Watch tutorial on YouTube
            </a>
          )}
        </article>
      )}
    </main>
  );
}
