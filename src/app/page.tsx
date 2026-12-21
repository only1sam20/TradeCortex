import Image from "next/image";
import Link from "next/link";
import { ProgrammePhases } from "@/components/programme-phases";
import { readPublicHome } from "@/lib/server/public-home";
import { AcademyIntroduction } from "./academy-introduction";
import styles from "./home.module.css";

export const dynamic = "force-dynamic";

export default async function Home() {
  const { data: home } = await readPublicHome();
  return (
    <main id="main-content" tabIndex={-1}>
      <section className="container hero">
        <div>
          <p className="eyebrow">Online trading academy</p>
          {home ? <h1 className={styles.copy}>{home.title}</h1> : (
            <h1>Learn to read<br className="hero-break" /> <span>the market.</span></h1>
          )}
          <p className={home ? `intro ${styles.copy}` : "intro"}>{home?.body
            ?? "Build a foundation in trading with Samuel Adeyemo, founder and lead tutor of TradeCortex. Explore TC27 for six months of teaching and guidance."}</p>
          <div className="actions">
            <Link className="button button-primary" href="/tc27">Explore TC27</Link>
            <Link className="button button-outline" href="/guides" prefetch={false}>Free trading guides</Link>
          </div>
        </div>
        <div className="cohort-art home-cohort-art">
          <Image
            src="/brand/tc27-logo.webp"
            alt="TC27 TradeCortex"
            width={924}
            height={384}
            unoptimized
            preload
          />
          <p>Trade Like Sam <span>2027 mentorship cohort</span></p>
          {home?.youtubeVideoId && <AcademyIntroduction videoId={home.youtubeVideoId} />}
        </div>
      </section>

      <section className="container programme-summary" aria-labelledby="programme-title">
        <h2 id="programme-title">TC27 at a glance</h2>
        <ProgrammePhases />
      </section>

      <section className="container guide-section" id="free-guides" aria-labelledby="guide-title">
        <h2 id="guide-title">Free trading guides</h2>
        <Link href="/guides" prefetch={false}>Browse guides</Link>
      </section>
    </main>
  );
}
