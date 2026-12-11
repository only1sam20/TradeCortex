import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { AccountFrame } from "@/components/account-frame";
import { SignOutButton } from "@/components/account-forms";
import { requestAccess } from "@/lib/server/auth";

export const metadata: Metadata = { title: "Student Portal" };

export default async function StudentPage() {
  const access = await requestAccess();
  if (access.kind === "visitor") redirect("/sign-in");
  if (access.kind !== "account") {
    return <AccountFrame title="Student Portal"><p role="status">Student access is temporarily unavailable.</p></AccountFrame>;
  }

  const hasTc27Access = access.activeCohortCodes.includes("TC27");
  return (
    <AccountFrame title="Student Portal">
      <p>{hasTc27Access ? "Your TC27 enrolment is active." : "You don’t have access to TC27 with this account."}</p>
      <SignOutButton />
    </AccountFrame>
  );
}
