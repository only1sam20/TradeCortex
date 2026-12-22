import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { AccountFrame } from "@/components/account-frame";
import { SignOutButton } from "@/components/account-forms";
import { FounderEnquiriesLink } from "@/components/founder-enquiries-link";
import { FounderMfaForm } from "@/components/founder-mfa-form";
import { founderFactorLabel, requestAccess } from "@/lib/server/auth";

export const metadata: Metadata = { title: "Admin Dashboard" };

export default async function AdminPage() {
  const access = await requestAccess();
  if (access.kind === "visitor") redirect("/sign-in");
  if (access.kind !== "account") {
    return <AccountFrame title="Admin Dashboard"><p role="status">Admin access is temporarily unavailable.</p></AccountFrame>;
  }

  const founder = access.session.actor === "founder_admin";
  const verified = founder && access.session.assuranceLevel === "aal2" && access.session.verifiedFactors.length > 0;
  const pendingFactor = access.hasVerifiedFactor ? undefined
    : access.totpFactors.find((factor) => factor.status === "unverified" && factor.label === founderFactorLabel);
  return (
    <AccountFrame title="Admin Dashboard">
      {verified ? (
        <>
          <p>Founder access verified.</p>
          <FounderEnquiriesLink />
          <Link className="button button-outline" href="/admin/students" prefetch={false}>Student roster</Link>
          <Link className="button button-outline" href="/admin/lessons" prefetch={false}>Lessons</Link>
          <Link className="button button-outline" href="/admin/content" prefetch={false}>Content</Link>
          <Link className="button button-outline" href="/admin/reviews" prefetch={false}>Reviews</Link>
        </>
      ) : founder ? (
        <>
          <p>Verify with your authenticator to open the Admin Dashboard.</p>
          <FounderMfaForm factors={access.session.verifiedFactors} pendingFactorId={pendingFactor?.id}
            canEnrol={access.hasRecentPassword && !access.hasVerifiedFactor} />
        </>
      ) : (
        <p>You don’t have access to the Admin Dashboard.</p>
      )}
      <SignOutButton />
    </AccountFrame>
  );
}
