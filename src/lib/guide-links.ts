import { z } from "zod";

export const guideSlug = z.string().max(100).regex(/^[a-z0-9]+(?:-[a-z0-9]+)*(?![\s\S])/);
export const guideVideoUrl = z.string().max(2048).regex(
  /^https:\/\/(?:(?:(?:www|m)\.)?youtube\.com\/(?:watch\?v=|shorts\/)|youtu\.be\/)[A-Za-z0-9_-]{11}(?![\s\S])/,
);
