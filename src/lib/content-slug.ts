import { z } from "zod";

export const contentSlug = z.string().max(100).regex(/^[a-z0-9]+(?:-[a-z0-9]+)*(?![\s\S])/);
