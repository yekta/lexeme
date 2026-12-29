import { books, readingPositions } from "@lexeme/db";
import { and, desc, eq, sql } from "drizzle-orm";
import { randomUUID } from "node:crypto";

import { progressAfterReading } from "./book-progress.ts";
import { db } from "./db.ts";
import { sentBookByKey } from "./sent-books.ts";

export type TReadingPosition = {
  book_key: string;
  position: string;
  progress: number;
  device: string;
  device_id: string | null;
  read_at: Date;
};

/** Saves each place unless one read later is already saved: the latest reading wins, whichever device it's from. */
export async function saveReadingPositions(userId: string, positions: TReadingPosition[]) {
  const now = new Date();
  const latest = new Map<string, TReadingPosition>();
  for (const position of positions) {
    // A device whose clock runs ahead mustn't win over everything read until then.
    const read_at = position.read_at > now ? now : position.read_at;
    const other = latest.get(position.book_key);
    if (!other || other.read_at < read_at) latest.set(position.book_key, { ...position, read_at });
  }
  if (latest.size === 0) return 0;
  const saved = await db
    .insert(readingPositions)
    .values([...latest.values()].map((position) => ({ user_id: userId, ...position })))
    .onConflictDoUpdate({
      target: [readingPositions.user_id, readingPositions.book_key],
      set: {
        position: sql`excluded.position`,
        progress: sql`excluded.progress`,
        device: sql`excluded.device`,
        device_id: sql`excluded.device_id`,
        read_at: sql`excluded.read_at`,
      },
      setWhere: sql`${readingPositions.read_at} < excluded.read_at`,
    })
    .returning({ book_key: readingPositions.book_key });
  return saved.length;
}

export async function listReadingPositions(userId: string, bookKey?: string) {
  return db
    .select()
    .from(readingPositions)
    .where(and(eq(readingPositions.user_id, userId), bookKey ? eq(readingPositions.book_key, bookKey) : undefined))
    .orderBy(desc(readingPositions.read_at));
}

/**
 * Shows reading done in Readest on the book in Lexeme. A book no Kindle has
 * sent yet gets a row of its own, when its title is known.
 */
export async function recordReadestReading(
  userId: string,
  reading: { book_key: string; progress: number; read_at: Date; title?: string; authors?: string },
) {
  const ofBook = and(eq(books.user_id, userId), eq(books.key, reading.book_key));
  const [existing] = await db.select().from(books).where(ofBook);
  const fields = progressAfterReading(existing, reading.progress, reading.read_at);
  if (existing) {
    await db.update(books).set(fields).where(eq(books.id, existing.id));
    return;
  }
  const title = reading.title || (await sentBookByKey(userId, reading.book_key))?.title;
  if (!title) return;
  await db
    .insert(books)
    .values({ id: randomUUID(), user_id: userId, key: reading.book_key, title, authors: reading.authors || null, ...fields })
    .onConflictDoNothing({ target: [books.user_id, books.key] });
}
