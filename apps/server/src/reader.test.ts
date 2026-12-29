import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { describe, it } from "node:test";

import { bookKeyOfBytes } from "./book-key.ts";
import { progressAfterReading } from "./book-progress.ts";
import { catalogFeed } from "./opds.ts";
import { newReaderPassword, readerCredentials, syncKeyOf } from "./reader-credentials.ts";

const md5 = (...parts: Uint8Array[]) => createHash("md5").update(Buffer.concat(parts)).digest("hex");

describe("bookKeyOfBytes", () => {
  it("hashes the samples KOReader does: 1 KB at 0, 1 KB, 4 KB, 16 KB...", async () => {
    const book = Buffer.from(Array.from({ length: 20_000 }, (_, i) => (i * 7 + (i >> 8)) % 256));
    const sample = (start: number) => book.subarray(start, start + 1024);
    assert.equal(await bookKeyOfBytes(book), md5(sample(0), sample(1024), sample(4096), sample(16384)));
  });

  it("takes what there is of a short file", async () => {
    const book = Buffer.from("short");
    assert.equal(await bookKeyOfBytes(book), md5(book));
  });
});

describe("readerCredentials", () => {
  const expected = { username: "me@example.com", syncKey: syncKeyOf("pass:word") };

  it("reads KOReader's headers and HTTP Basic as the same login", () => {
    const sync = new Headers({ "x-auth-user": expected.username, "x-auth-key": expected.syncKey });
    const basic = new Headers({ authorization: `Basic ${Buffer.from("me@example.com:pass:word").toString("base64")}` });
    assert.deepEqual(readerCredentials(sync), expected);
    assert.deepEqual(readerCredentials(basic), expected);
  });

  it("finds none in a request without a login, or with half of one", () => {
    assert.equal(readerCredentials(new Headers()), undefined);
    assert.equal(readerCredentials(new Headers({ "x-auth-user": "me@example.com" })), undefined);
    assert.equal(readerCredentials(new Headers({ authorization: "Bearer lx_1" })), undefined);
  });
});

describe("newReaderPassword", () => {
  it("is four groups without look-alike characters", () => {
    assert.match(newReaderPassword(), /^([a-hj-km-np-z2-9]{4}-){3}[a-hj-km-np-z2-9]{4}$/);
  });
});

describe("progressAfterReading", () => {
  const readAt = new Date("2026-12-28T10:00:00Z");
  const before = new Date("2026-12-01T10:00:00Z");

  it("follows the reader back and forth in a book being read", () => {
    const book = { status: "reading", progress: 0.6, finished_at: null };
    assert.deepEqual(progressAfterReading(book, 0.4, readAt), {
      progress: 0.4,
      status: "reading",
      finished_at: null,
      last_read_at: readAt,
    });
  });

  it("finishes a book read to the end", () => {
    const after = progressAfterReading(undefined, 1, readAt);
    assert.equal(after.status, "finished");
    assert.equal(after.finished_at, readAt);
  });

  it("keeps a finished book finished when it's opened again", () => {
    const after = progressAfterReading({ status: "finished", progress: 1, finished_at: before }, 0.1, readAt);
    assert.equal(after.status, "finished");
    assert.equal(after.progress, 1);
    assert.equal(after.finished_at, before);
  });
});

describe("catalogFeed", () => {
  it("escapes titles and links", () => {
    const feed = catalogFeed("https://api.test/api/reader", [
      {
        id: "1",
        title: "Pride & <Prejudice>\u0001",
        authors: ['Jane "J" Austen'],
        url: "https://api.test/a?b=1&c=2",
        contentType: "application/epub+zip",
        sizeBytes: 10,
        updatedAt: new Date(0),
      },
    ]);
    assert.ok(feed.includes("<title>Pride &amp; &lt;Prejudice&gt;</title>"));
    assert.ok(feed.includes("<name>Jane &quot;J&quot; Austen</name>"));
    assert.ok(feed.includes('href="https://api.test/a?b=1&amp;c=2"'));
  });
});
