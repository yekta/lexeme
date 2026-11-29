import { createFileRoute } from "@tanstack/react-router";

import { ReadingListPage, ReadingRoute } from "@/components/reading-list-page";
import { DividedVirtualList } from "@/components/window-virtual-grid";
import { WordRow } from "@/components/word-row";
import { useBookReading, useIsCard, type TLookup } from "@/hooks/data/use-reading";
import { useListSearch } from "@/hooks/use-list-search";

export const Route = createFileRoute("/reading/$id/words")({
  component: () => (
    <ReadingRoute>
      <BookWordsPage />
    </ReadingRoute>
  ),
});

function BookWordsPage() {
  const { id } = Route.useParams();
  const reading = useBookReading(id);
  const isCard = useIsCard();
  const search = useListSearch(reading.words, lookupText);
  return (
    <ReadingListPage
      navTitle={reading.book?.title ?? "Book"}
      title="Words"
      count={reading.words.length}
      search={{ ...search, placeholder: "Search words or sentences" }}
      backHref={`/reading/${id}`}
      isError={reading.isError}
      error={reading.error}
      onRetry={reading.refetch}
    >
      <DividedVirtualList
        items={search.matches}
        estimateRowHeight={90}
        getKey={(lookup) => lookup.id}
        renderItem={(lookup) => <WordRow lookup={lookup} isCard={isCard(lookup)} />}
      />
    </ReadingListPage>
  );
}

function lookupText(lookup: TLookup) {
  return [lookup.word, lookup.context];
}
