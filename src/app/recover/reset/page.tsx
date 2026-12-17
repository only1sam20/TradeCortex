import type { Metadata } from "next";
import { AccountFrame } from "@/components/account-frame";
import { CompleteRecoveryForm } from "@/components/account-flow-forms";
import { accountFlowConfig, currentRecoveryToken } from "@/lib/server/account-flow";

export const metadata: Metadata = { title: "Reset your password", robots: { index: false, follow: false } };
export const dynamic = "force-dynamic";

export default async function ResetPage() {
  return <AccountFrame title="Reset your password">
    {accountFlowConfig() ? <CompleteRecoveryForm initiallyReady={Boolean(await currentRecoveryToken())} /> : <p role="status">Account recovery is unavailable in this environment.</p>}
  </AccountFrame>;
}
