export type TCatalogBook = {
  id: string;
  title: string;
  authors: string[];
  url: string;
  contentType: string;
  sizeBytes: number;
  updatedAt: Date;
};

const FEED_TYPE = "application/atom+xml;profile=opds-catalog;kind=acquisition";
export const FEED_CONTENT_TYPE = `${FEED_TYPE};charset=utf-8`;

const ENTITIES: Record<string, string> = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&apos;" };

function escapeXml(text: string) {
  return (
    text
      // Control characters aren't allowed in XML, even escaped.
      // eslint-disable-next-line no-control-regex
      .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, "")
      .replace(/[&<>"']/g, (char) => ENTITIES[char]!)
  );
}

function entry(book: TCatalogBook) {
  const authors = book.authors.map((name) => `<author><name>${escapeXml(name)}</name></author>`).join("");
  return `<entry><title>${escapeXml(book.title)}</title><id>urn:uuid:${book.id}</id><updated>${book.updatedAt.toISOString()}</updated>${authors}<link rel="http://opds-spec.org/acquisition" href="${escapeXml(book.url)}" type="${book.contentType}" length="${book.sizeBytes}"/></entry>`;
}

/** An OPDS catalog: the feed book readers browse and download from. */
export function catalogFeed(selfUrl: string, books: TCatalogBook[]) {
  const updatedAt = new Date(Math.max(0, ...books.map((book) => book.updatedAt.getTime())));
  return `<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:opds="http://opds-spec.org/2010/catalog"><id>${escapeXml(selfUrl)}</id><title>Lexeme</title><updated>${updatedAt.toISOString()}</updated><link rel="self" href="${escapeXml(selfUrl)}" type="${FEED_TYPE}"/><link rel="start" href="${escapeXml(selfUrl)}" type="${FEED_TYPE}"/>
${books.map(entry).join("\n")}
</feed>
`;
}
