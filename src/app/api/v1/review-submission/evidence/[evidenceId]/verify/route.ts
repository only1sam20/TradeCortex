// Keep the request within the database's two-minute verification lease.
export const maxDuration = 60;

export { verifyEvidence as POST } from "@/lib/server/review-evidence-intake";
