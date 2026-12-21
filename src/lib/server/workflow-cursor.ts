import "server-only";

import { createHmac, timingSafeEqual } from "node:crypto";
import { z } from "zod";
import { contentSlug } from "@/lib/content-slug";

const positionSchema = z.tuple([z.iso.datetime(), z.uuid()]);
const lessonPositionSchema = z.number().int().min(1).max(2147483647);
type Position = z.infer<typeof positionSchema>;
type Scope = readonly (string | null)[];

export function workflowKey() {
  const value = process.env.TC_WORKFLOW_SECRET;
  return value && /^[a-f0-9]{64}$/i.test(value) ? Buffer.from(value, "hex") : null;
}

function signature(key: Buffer, scope: Scope, payload: string) {
  return createHmac("sha256", key).update(JSON.stringify([...scope, payload])).digest();
}

function writeCursor(position: Position | number | string, key: Buffer, scope: Scope) {
  const payload = Buffer.from(JSON.stringify(position)).toString("base64url");
  return `${payload}.${signature(key, scope, payload).toString("base64url")}`;
}

function readCursor<T>(token: string, key: Buffer, scope: Scope, schema: z.ZodType<T>) {
  const match = /^([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]{43})$/.exec(token);
  if (!match) return null;
  const supplied = Buffer.from(match[2], "base64url");
  if (supplied.toString("base64url") !== match[2] || !timingSafeEqual(supplied, signature(key, scope, match[1]))) return null;
  try {
    const result = schema.safeParse(JSON.parse(Buffer.from(match[1], "base64url").toString("utf8")));
    return result.success ? result.data : null;
  } catch {
    return null;
  }
}

export function writeAdminCursor(position: Position, key: Buffer, scope: Scope) {
  return writeCursor(position, key, scope);
}

export function readAdminCursor(token: string, key: Buffer, scope: Scope) {
  return readCursor(token, key, scope, positionSchema);
}

export function writeLessonCursor(position: number, key: Buffer, scope: Scope) {
  return writeCursor(position, key, scope);
}

export function readLessonCursor(token: string, key: Buffer, scope: Scope) {
  return readCursor(token, key, scope, lessonPositionSchema);
}

export function writeContentCursor(id: string, key: Buffer, scope: Scope) {
  return writeCursor(id, key, scope);
}

export function readContentCursor(token: string, key: Buffer, scope: Scope) {
  return readCursor(token, key, scope, z.uuid());
}

type PublicSlugScope = "public-guides" | "public-mentorships";

export function writePublicSlugCursor(slug: string, key: Buffer, scope: PublicSlugScope) {
  return writeCursor(slug, key, [scope]);
}

export function readPublicSlugCursor(token: string, key: Buffer, scope: PublicSlugScope) {
  return readCursor(token, key, [scope], contentSlug);
}

export function writePublicReviewCursor(position: Position, key: Buffer, mentorshipSlug: string | null) {
  return writeCursor(position, key, ["public-reviews", mentorshipSlug]);
}

export function readPublicReviewCursor(token: string, key: Buffer, mentorshipSlug: string | null) {
  return readCursor(token, key, ["public-reviews", mentorshipSlug], positionSchema);
}
