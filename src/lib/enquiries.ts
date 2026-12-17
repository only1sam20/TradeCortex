export const enquiryStates = ["new", "reviewed", "linked", "closed"] as const;
export type EnquiryState = typeof enquiryStates[number];

export const enquiryStateLabels: Record<EnquiryState, string> = {
  new: "New",
  reviewed: "Reviewed",
  linked: "Linked",
  closed: "Closed",
};

export const enquiryLimits = { name: 120, email: 254, message: 2000 } as const;
