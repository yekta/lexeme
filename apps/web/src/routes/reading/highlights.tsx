import { createFileRoute } from "@tanstack/react-router";
import { useCallback, useMemo } from "react";

import { HighlightItem } from "@/components/highlight-item";
import { ReadingListPage, ReadingRoute } from "@/components/reading-list-page";
import { DividedVirtualList } from "@/components/window-virtual-grid";
import { useReading, type THighlight } from "@/hooks/data/use-reading";
import { useListSearch } from "@/hooks/use-list-search";

export const Route = createFileRoute("/reading/highlights")({
  component: () => (
    <ReadingRoute>
      <HighlightsPage />
    </ReadingRoute>
  ),
});

function HighlightsPage() {
  const reading = useReading();
  const highlights = useMemo(
    () => [...reading.highlights].sort((a, b) => b.highlighted_at - a.highlighted_at),
    [reading.highlights],
  );
  const titles = useMemo(() => new Map(reading.books.map((book) => [book.id, book.title])), [reading.books]);
  const search = useListSearch(
    highlights,
    useCallback(
      (highlight: THighlight) => [highlight.text, highlight.note, highlight.chapter, titles.get(highlight.book_id)],
      [titles],
    ),
  );

  return (
    <ReadingListPage
      navTitle="Highlights"
      title="Highlights"
      count={highlights.length}
      search={{ ...search, placeholder: "Search highlights, notes or books" }}
      backHref="/reading"
      isError={reading.isError}
      error={reading.error}
      onRetry={reading.refetch}
    >
      <DividedVirtualList
        items={search.matches}
        estimateRowHeight={90}
        getKey={(highlight) => highlight.id}
        renderItem={(highlight) => <HighlightItem highlight={highlight} bookTitle={titles.get(highlight.book_id)} />}
      />
    </ReadingListPage>
  );
}
