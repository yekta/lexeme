import { createFileRoute } from "@tanstack/react-router";
import { useCallback, useMemo } from "react";

import { ReadingListPage, ReadingRoute } from "@/components/reading-list-page";
import { DividedVirtualList } from "@/components/window-virtual-grid";
import { WordRow } from "@/components/word-row";
import { useIsCard, useReading, type TLookup } from "@/hooks/data/use-reading";
import { useListSearch } from "@/hooks/use-list-search";

export const Route = createFileRoute("/reading/words")({
  component: () => (
    <ReadingRoute>
      <WordsPage />
    </ReadingRoute>
  ),
});

function WordsPage() {
  const reading = useReading();
  const isCard = useIsCard();
  const words = useMemo(
    () => [...reading.lookups].sort((a, b) => b.looked_up_at - a.looked_up_at),
    [reading.lookups],
  );
  const titles = useMemo(() => new Map(reading.books.map((book) => [book.id, book.title])), [reading.books]);
  const search = useListSearch(
    words,
    useCallback(
      (lookup: TLookup) => [lookup.word, lookup.context, lookup.book_id ? titles.get(lookup.book_id) : undefined],
      [titles],
    ),
  );

  return (
    <ReadingListPage
      navTitle="Words"
      title="Words"
      count={words.length}
      search={{ ...search, placeholder: "Search words, sentences or books" }}
      backHref="/reading"
      isError={reading.isError}
      error={reading.error}
      onRetry={reading.refetch}
    >
      <DividedVirtualList
        items={search.matches}
        estimateRowHeight={110}
        getKey={(lookup) => lookup.id}
        renderItem={(lookup) => (
          <WordRow
            lookup={lookup}
            isCard={isCard(lookup)}
            bookTitle={lookup.book_id ? titles.get(lookup.book_id) : undefined}
          />
        )}
      />
    </ReadingListPage>
  );
}
