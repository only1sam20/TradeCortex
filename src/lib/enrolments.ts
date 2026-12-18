export const enrolmentStates = ["invited", "active", "paused", "ended"] as const;
export const deliveryStates = ["queued", "leased", "accepted", "failed", "uncertain", "cancelled"] as const;

export const enrolmentLabels: Record<typeof enrolmentStates[number], string> = {
  invited: "Invitation pending", active: "Active", paused: "Paused", ended: "Ended",
};

export const deliveryLabels: Record<typeof deliveryStates[number], string> = {
  queued: "Queued", leased: "Sending", accepted: "Accepted by mail provider",
  failed: "Send failed", uncertain: "Delivery uncertain", cancelled: "Cancelled",
};
