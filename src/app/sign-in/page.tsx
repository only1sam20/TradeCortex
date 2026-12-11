import type { Metadata } from "next";
import { AccountFrame } from "@/components/account-frame";
import { SignInForm } from "@/components/account-forms";
import { authConfig } from "@/lib/server/config";

export const metadata: Metadata = { title: "Sign in" };
export const dynamic = "force-dynamic";

export default function SignInPage() {
  return (
    <AccountFrame title="Sign in">
      {authConfig() ? (
        <>
          <p>Use the email address linked to your TradeCortex account.</p>
          <SignInForm />
        </>
      ) : <p role="status">Account sign-in is unavailable in this environment.</p>}
    </AccountFrame>
  );
}
