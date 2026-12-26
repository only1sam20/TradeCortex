import "server-only";

import sharp from "sharp";
import type { ReviewEvidenceMedia } from "./review-evidence-config";
import { reviewDerivativeLimit } from "./review-image-bytes";

export const reviewImageFormats = { "image/png": "png", "image/jpeg": "jpeg", "image/webp": "webp" } as const;

function matchesImageHeader(bytes: Uint8Array, mediaType: ReviewEvidenceMedia) {
  if (mediaType === "image/jpeg") return bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255;
  if (mediaType === "image/png") return [137, 80, 78, 71, 13, 10, 26, 10].every((value, index) => bytes[index] === value);
  return bytes.length >= 12 && Buffer.from(bytes.subarray(0, 4)).toString("ascii") === "RIFF"
    && Buffer.from(bytes.subarray(8, 12)).toString("ascii") === "WEBP";
}

export async function makeReviewDerivative(bytes: Uint8Array, mediaType: ReviewEvidenceMedia, maxPixels: number) {
  if (!matchesImageHeader(bytes, mediaType)) return null;
  try {
    const image = sharp(bytes, { limitInputPixels: maxPixels, failOn: "warning", sequentialRead: true });
    const meta = await image.metadata();
    if (meta.format !== reviewImageFormats[mediaType] || (meta.pages ?? 1) !== 1
      || !meta.width || !meta.height || meta.width * meta.height > maxPixels) return null;
    const derivative = await image.autoOrient().resize({ width: 1600, height: 1600, fit: "inside", withoutEnlargement: true })
      .toFormat(reviewImageFormats[mediaType]).toBuffer();
    return derivative.length > 0 && derivative.length <= reviewDerivativeLimit ? derivative : null;
  } catch {
    return null;
  }
}
