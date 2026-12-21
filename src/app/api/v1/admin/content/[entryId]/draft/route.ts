import { adminContentMutation, contentBodyMaxBytes, contentDraftSchema, saveAdminContentDraft } from "@/lib/server/admin-content";

export const PUT = adminContentMutation(contentDraftSchema, saveAdminContentDraft, contentBodyMaxBytes);
