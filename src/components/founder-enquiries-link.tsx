import Link from "next/link";

export function FounderEnquiriesLink() {
  return <Link className="button button-primary" href="/admin/enquiries" prefetch={false}>Open enquiries</Link>;
}
