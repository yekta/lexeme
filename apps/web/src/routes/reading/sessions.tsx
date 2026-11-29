import { createFileRoute } from "@tanstack/react-router";
import { useCallback, useMemo } from "react";

import { ReadingListPage, ReadingRoute } from "@/components/reading-list-page";
import { SessionRow } from "@/components/session-row";
import { DividedVirtualList } from "@/components/window-virtual-grid";
import { useReading, type TReadingSession } from "@/hooks/data/use-reading";
import { useListSearch } from "@/hooks/use-list-search";
import { sessionDayTexts } from "@/lib/relative-day";

export const Route = createFileRoute("/reading/sessions")({
  component: () => (
    <ReadingRoute>
      <SessionsPage />
    </ReadingRoute>
  ),
});

function SessionsPage() {
  const reading = useReading();
  const titles = useMemo(() => new Map(reading.books.map((book) => [book.id, book.title])), [reading.books]);
  const search = useListSearch(
    reading.sessions,
    useCallback(
      (session: TReadingSession) => [titles.get(session.book_id), ...sessionDayTexts(session.started_at)],
      [titles],
    ),
  );
  return (
    <ReadingListPage
      navTitle="Sessions"
      title="Sessions"
      count={reading.sessions.length}
      search={{ ...search, placeholder: "Search books or dates" }}
      backHref="/reading"
      isError={reading.isError}
      error={reading.error}
      onRetry={reading.refetch}
    >
      <DividedVirtualList
        items={search.matches}
        estimateRowHeight={66}
        getKey={(session) => `${session.book_id}-${session.started_at}`}
        renderItem={(session) => <SessionRow session={session} bookTitle={titles.get(session.book_id)} />}
      />
    </ReadingListPage>
  );
}
