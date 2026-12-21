import type { ContentKind } from "@/lib/server/admin-content";

export const contentLabels = {
  home: "Home",
  founder: "Founder",
  guide: "Guide",
  mentorship: "Mentorship",
  cohort: "Cohort",
} satisfies Record<ContentKind, string>;

export const contentKinds = Object.keys(contentLabels) as ContentKind[];
