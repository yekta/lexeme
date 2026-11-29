import { createFileRoute } from "@tanstack/react-router";

import { ReadingListPage, ReadingRoute } from "@/components/reading-list-page";
import { SessionRow } from "@/components/session-row";
import { DividedVirtualList } from "@/components/window-virtual-grid";
import { useBookReading, type TReadingSession } from "@/hooks/data/use-reading";
import { useListSearch } from "@/hooks/use-list-search";
import { sessionDayTexts } from "@/lib/relative-day";

export const Route = createFileRoute("/reading/$id/sessions")({
  component: () => (
    <ReadingRoute>
      <SessionsPage />
    </ReadingRoute>
  ),
});

function SessionsPage() {
  const { id } = Route.useParams();
  const reading = useBookReading(id);
  const search = useListSearch(reading.sessions, sessionText);
  return (
    <ReadingListPage
      navTitle={reading.book?.title ?? "Book"}
      title="Sessions"
      count={reading.sessions.length}
      search={{ ...search, placeholder: "Search dates" }}
      backHref={`/reading/${id}`}
      isError={reading.isError}
      error={reading.error}
      onRetry={reading.refetch}
    >
      <DividedVirtualList
        items={search.matches}
        estimateRowHeight={49}
        getKey={(session) => String(session.started_at)}
        renderItem={(session) => <SessionRow session={session} />}
      />
    </ReadingListPage>
  );
}

function sessionText(session: TReadingSession) {
  return sessionDayTexts(session.started_at);
}
