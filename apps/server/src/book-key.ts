import { createHash } from "node:crypto";

const SAMPLE_BYTES = 1024;

/** Where KOReader samples a file; its first shift wraps around to 0, and so does this one. */
const SAMPLE_OFFSETS = Array.from({ length: 12 }, (_, i) => SAMPLE_BYTES << (2 * (i - 1)));

/**
 * KOReader's and Readest's identity for a book file: the MD5 of samples of its
 * content. It's what `books.key` holds for a book synced from an e-reader.
 */
export async function bookKeyOf(size: number, read: (start: number, end: number) => Promise<Uint8Array> | Uint8Array) {
  const hash = createHash("md5");
  for (const start of SAMPLE_OFFSETS) {
    if (start >= size) break;
    hash.update(await read(start, Math.min(size, start + SAMPLE_BYTES)));
  }
  return hash.digest("hex");
}

export function bookKeyOfBytes(bytes: Uint8Array) {
  return bookKeyOf(bytes.byteLength, (start, end) => bytes.subarray(start, end));
}
