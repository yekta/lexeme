import { books, sentBooks } from "@lexeme/db";
import { and, desc, eq, inArray } from "drizzle-orm";
import { Hono, type Context } from "hono";
import { z } from "zod";

import { db } from "../db.ts";
import { ApiError } from "../errors.ts";
import { parseBody } from "../http.ts";
import { catalogFeed, FEED_CONTENT_TYPE } from "../opds.ts";
import { readerCredentials } from "../reader-credentials.ts";
import { authenticateReader } from "../reader-login.ts";
import { listReadingPositions, recordReadestReading, saveReadingPositions } from "../reading-positions.ts";
import { fillBookKeys, findSentBook } from "../sent-books.ts";
import { getObject } from "../storage.ts";
import { READER_URL } from "../urls.ts";

/** Formats whose places KOReader and Readest both write the same way. */
const CATALOG_EXTENSIONS = ["epub", "pdf", "cbz", "fb2"];

const progressRequest = z.object({
  document: z.string().trim().min(1).max(500),
  progress: z.union([z.string(), z.number()]).transform(String).pipe(z.string().min(1).max(5000)),
  percentage: z.number().transform((value) => Math.min(1, Math.max(0, value))),
  device: z.string().trim().max(200).optional(),
  device_id: z.string().trim().max(200).nullish(),
  metadata: z
    .object({ title: z.string().trim().max(1000).optional(), authors: z.string().trim().max(1000).optional() })
    .nullish()
    .catch(null),
});

async function readerUser(c: Context) {
  const credentials = readerCredentials(c.req.raw.headers);
  return credentials && authenticateReader(credentials);
}

async function requireReader(c: Context) {
  const userId = await readerUser(c);
  if (!userId) throw new ApiError("UNAUTHORIZED", "That email or password isn't right. Make a new password in Lexeme.");
  return userId;
}

async function requireCatalogReader(c: Context) {
  // Book readers ask for the login only when they're challenged for it.
  c.header("WWW-Authenticate", 'Basic realm="Lexeme", charset="UTF-8"');
  const userId = await requireReader(c);
  c.header("WWW-Authenticate", undefined);
  return userId;
}

function isInCatalog(book: { file_name: string }) {
  return CATALOG_EXTENSIONS.includes(book.file_name.split(".").pop()?.toLowerCase() ?? "");
}

/**
 * What Readest talks to, all under one address: an OPDS catalog of the sent
 * books, and KOReader's progress sync protocol. Both are other apps' formats,
 * so they aren't operations of the public API.
 */
export const readerRoutes = new Hono()
  .get("/", async (c) => {
    const userId = await requireCatalogReader(c);
    await fillBookKeys(userId);
    const sent = await db
      .select()
      .from(sentBooks)
      .where(eq(sentBooks.user_id, userId))
      .orderBy(desc(sentBooks.created_at));
    const keys = sent.flatMap((book) => book.book_key ?? []);
    const known = keys.length
      ? await db.select().from(books).where(and(eq(books.user_id, userId), inArray(books.key, keys)))
      : [];
    const byKey = new Map(known.map((book) => [book.key, book]));
    const feed = catalogFeed(
      READER_URL,
      sent.filter(isInCatalog).map((book) => {
        const details = book.book_key ? byKey.get(book.book_key) : undefined;
        return {
          id: book.id,
          title: details?.title ?? book.title,
          authors: details?.authors?.split("\n").filter(Boolean) ?? [],
          url: `${READER_URL}/books/${book.id}/${encodeURIComponent(book.file_name)}`,
          contentType: book.content_type,
          sizeBytes: book.size_bytes,
          updatedAt: book.created_at,
        };
      }),
    );
    return c.body(feed, 200, { "Content-Type": FEED_CONTENT_TYPE });
  })
  .get("/books/:id/:file_name", async (c) => {
    const userId = await requireCatalogReader(c);
    const id = z.uuid().safeParse(c.req.param("id"));
    if (!id.success) throw new ApiError("NOT_FOUND", "That book isn't in your sent books.");
    const book = await findSentBook(userId, id.data);
    const { body, length } = await getObject(book.storage_key);
    return new Response(body, {
      headers: {
        "Content-Type": book.content_type,
        "Content-Disposition": `attachment; filename*=UTF-8''${encodeURIComponent(book.file_name)}`,
        ...(length !== undefined ? { "Content-Length": String(length) } : {}),
      },
    });
  })

  .get("/users/auth", async (c) => {
    await requireReader(c);
    return c.json({ authorized: "OK" });
  })
  // Apps try to register a login that was refused; accounts are only made in Lexeme.
  .post("/users/create", (c) => c.json({ code: 2002, message: "Make a password for this in Lexeme." }, 402))
  .get("/syncs/progress/:document", async (c) => {
    const userId = await requireReader(c);
    const [place] = await listReadingPositions(userId, c.req.param("document"));
    if (!place) return c.json({});
    return c.json({
      document: place.book_key,
      progress: place.position,
      percentage: place.progress,
      device: place.device,
      device_id: place.device_id ?? place.device,
      timestamp: Math.floor(place.read_at.getTime() / 1000),
    });
  })
  .put("/syncs/progress", async (c) => {
    const userId = await requireReader(c);
    const input = await parseBody(c, progressRequest);
    const readAt = new Date();
    await saveReadingPositions(userId, [
      {
        book_key: input.document,
        position: input.progress,
        progress: input.percentage,
        device: input.device || "Readest",
        device_id: input.device_id || null,
        read_at: readAt,
      },
    ]);
    await recordReadestReading(userId, {
      book_key: input.document,
      progress: input.percentage,
      read_at: readAt,
      title: input.metadata?.title,
      authors: input.metadata?.authors,
    });
    return c.json({ document: input.document, timestamp: Math.floor(readAt.getTime() / 1000) });
  });
