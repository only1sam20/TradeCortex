import type { Metadata } from "next";
import { cookies } from "next/headers";
import { AccountFrame } from "@/components/account-frame";
import { StudentSetupForm } from "@/components/account-flow-forms";
import { accountFlowConfig, currentSetupDigest } from "@/lib/server/account-flow";
import { isSessionCookie } from "@/lib/server/auth";

export const metadata: Metadata = { title: "Activate your TC27 place", robots: { index: false, follow: false } };
export const dynamic = "force-dynamic";

export default async function SetupPage() {
  const config = accountFlowConfig();
  const initiallyReady = Boolean(config && await currentSetupDigest(config));
  const signedIn = (await cookies()).getAll().some(({ name }) => isSessionCookie(name));
  return <AccountFrame title="Activate your TC27 place">
    {config ? <StudentSetupForm initiallyReady={initiallyReady} signedIn={signedIn} /> : <p role="status">Account setup is unavailable in this environment.</p>}
  </AccountFrame>;
}
