import { createFileRoute } from "@tanstack/react-router";

import { HighlightItem } from "@/components/highlight-item";
import { ReadingListPage, ReadingRoute } from "@/components/reading-list-page";
import { DividedVirtualList } from "@/components/window-virtual-grid";
import { useBookReading, type THighlight } from "@/hooks/data/use-reading";
import { useListSearch } from "@/hooks/use-list-search";

export const Route = createFileRoute("/reading/$id/highlights")({
  component: () => (
    <ReadingRoute>
      <HighlightsPage />
    </ReadingRoute>
  ),
});

function HighlightsPage() {
  const { id } = Route.useParams();
  const reading = useBookReading(id);
  const search = useListSearch(reading.highlights, highlightText);
  return (
    <ReadingListPage
      navTitle={reading.book?.title ?? "Book"}
      title="Highlights"
      count={reading.highlights.length}
      search={{ ...search, placeholder: "Search highlights or notes" }}
      backHref={`/reading/${id}`}
      isError={reading.isError}
      error={reading.error}
      onRetry={reading.refetch}
    >
      <DividedVirtualList
        items={search.matches}
        estimateRowHeight={90}
        getKey={(highlight) => highlight.id}
        renderItem={(highlight) => <HighlightItem highlight={highlight} />}
      />
    </ReadingListPage>
  );
}

function highlightText(highlight: THighlight) {
  return [highlight.text, highlight.note, highlight.chapter];
}
