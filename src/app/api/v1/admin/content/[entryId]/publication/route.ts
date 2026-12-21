import { adminContentMutation, contentPublicationSchema, publishAdminContent } from "@/lib/server/admin-content";

export const PUT = adminContentMutation(contentPublicationSchema, publishAdminContent);
