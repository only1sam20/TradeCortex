import { z } from "zod";

export const lessonMaterialUrl = z.string().max(2048).refine((value) => {
  if (!value.startsWith("https://") || /[\s\\]/.test(value)) return false;
  const url = URL.parse(value);
  return !!url && url.protocol === "https:" && !url.username && !url.password;
});

export const privateReplayUrl = z.string().max(2048)
  .regex(/^https:\/\/t\.me\/c\/[1-9][0-9]*\/[1-9][0-9]*(?:\/[1-9][0-9]*)?$/)
  .refine((value) => URL.parse(value)?.href === value);

export const telegramInviteUrl = z.string().max(2048)
  .regex(/^https:\/\/t\.me\/(?:\+\d*[A-Za-z_-][A-Za-z0-9_-]*|joinchat\/[A-Za-z0-9_-]+)$/)
  .refine((value) => URL.parse(value)?.href === value);

export const liveClassUrl = z.union([privateReplayUrl, telegramInviteUrl]);
