import type { Metadata } from "next";
import Link from "next/link";
import type { ReactNode } from "react";
import { SiteHeader } from "@/components/site-header";
import "./globals.css";

export const metadata: Metadata = {
  title: {
    default: "TradeCortex | Trading Academy",
    template: "%s | TradeCortex",
  },
  description:
    "Learn trading fundamentals and explore TC27, the 2027 Trade Like Sam mentorship cohort.",
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en-GB">
      <body>
        <a className="skip-link" href="#main-content">
          Skip to content
        </a>
        <SiteHeader />
        {children}
        <footer className="site-footer">
          <div className="container footer-row">
            <Link className="wordmark" href="/">
              Trade<span>Cortex</span>
            </Link>
            <nav aria-label="Footer" className="footer-nav">
              <Link href="/tc27">Explore TC27</Link>
              <Link href="/student">Student Portal</Link>
            </nav>
          </div>
        </footer>
      </body>
    </html>
  );
}
