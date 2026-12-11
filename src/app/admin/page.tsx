import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { AccountFrame } from "@/components/account-frame";
import { SignOutButton } from "@/components/account-forms";
import { requestAccess } from "@/lib/server/auth";

export const metadata: Metadata = { title: "Admin Dashboard" };

export default async function AdminPage() {
  const access = await requestAccess();
  if (access.kind === "visitor") redirect("/sign-in");
  if (access.kind !== "account") {
    return <AccountFrame title="Admin Dashboard"><p role="status">Admin access is temporarily unavailable.</p></AccountFrame>;
  }

  const founder = access.session.actor === "founder_admin";
  const verified = founder && access.session.assuranceLevel === "aal2" && access.session.verifiedFactors.length > 0;
  return (
    <AccountFrame title="Admin Dashboard">
      {verified ? (
        <p>Founder access verified.</p>
      ) : founder ? (
        <p>Verify with your authenticator to open the Admin Dashboard.</p>
      ) : (
        <p>You don’t have access to the Admin Dashboard.</p>
      )}
      <SignOutButton />
    </AccountFrame>
  );
}
