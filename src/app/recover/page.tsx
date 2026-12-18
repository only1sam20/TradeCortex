import type { Metadata } from "next";
import Link from "next/link";
import { AccountFrame } from "@/components/account-frame";
import { RequestRecoveryForm } from "@/components/account-flow-forms";
import { accountFlowConfig } from "@/lib/server/account-flow";

export const metadata: Metadata = { title: "Recover your account", robots: { index: false, follow: false } };
export const dynamic = "force-dynamic";

export default function RecoverPage() {
  return <AccountFrame title="Recover your account">
    {accountFlowConfig() ? <RequestRecoveryForm /> : <p role="status">Account recovery is unavailable in this environment.</p>}
    <Link href="/sign-in">Return to sign in</Link>
  </AccountFrame>;
}
