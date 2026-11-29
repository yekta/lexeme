import { mutators, queries, type TBookRow, type THighlightRow, type TLookupRow } from "@lexeme/contracts";
import {
  bookDays,
  dayKey,
  DEFAULT_DAILY_GOAL_MINUTES,
  DEFAULT_DAY_STARTS_AT,
  DEFAULT_HIDE_SHORT_SESSIONS,
  lastDays,
  readingDate,
  readingSessions,
  readingStreak,
  secondsByDay,
  withoutShortSessions,
  type TBookDay,
  type TReadingDay,
  type TPositionUnit,
  type TReadingSession,
} from "@lexeme/shared";
import { useQuery, useZero } from "@rocicorp/zero/react";
import { useMemo } from "react";

import { commit } from "@/zero/mutate";
import { useZeroStatus } from "@/zero/status";

export type TBook = TBookRow;
export type THighlight = THighlightRow;
export type TLookup = TLookupRow;
export type { TBookDay, TReadingSession };

export type TReadingGoal = { daily_minutes: number; day_starts_at: number };

/** The reading goal, or the defaults until the user sets one. */
export function useReadingGoal() {
  const [row, details] = useQuery(queries.readingGoal());
  const goal: TReadingGoal = {
    daily_minutes: row?.daily_minutes ?? DEFAULT_DAILY_GOAL_MINUTES,
    day_starts_at: row?.day_starts_at ?? DEFAULT_DAY_STARTS_AT,
  };
  return { goal, ...useZeroStatus(Boolean(row), details) };
}

export function useUpdateReadingGoal() {
  const zero = useZero();
  return {
    mutateAsync: async (goal: TReadingGoal) => {
      commit(zero.mutate(mutators.readingGoal.update(goal)), {
        kind: "reading_goals",
        message: "Failed to save the reading goal",
      });
    },
  };
}

/** Whether places in a book show as Kindle locations or pages: the latest choice, made here or on the Kindle. */
export function usePositionUnit() {
  const zero = useZero();
  const [row] = useQuery(queries.readingGoal());
  const unit: TPositionUnit = row?.position_unit === "page" ? "page" : "location";
  const setUnit = (position_unit: TPositionUnit) =>
    commit(zero.mutate(mutators.readingGoal.setPositionUnit({ position_unit })), {
      kind: "reading_goals",
      message: "Failed to save the progress units",
    });
  return { unit, setUnit };
}

/** Whether sessions under two minutes are left out of reading time and lists: the latest choice, made here or on the Kindle. */
export function useHideShortSessions() {
  const zero = useZero();
  const [row] = useQuery(queries.readingGoal());
  const hide = row?.hide_short_sessions ?? DEFAULT_HIDE_SHORT_SESSIONS;
  const setHide = (hide_short_sessions: boolean) =>
    commit(zero.mutate(mutators.readingGoal.setHideShortSessions({ hide_short_sessions })), {
      kind: "reading_goals",
      message: "Failed to save the short sessions setting",
    });
  return { hide, setHide };
}

/** Everything the e-readers reported, for the reading screens, with days cut where the user's day starts. */
export function useReading() {
  const [books, booksDetails] = useQuery(queries.books());
  const [pageReads, pageReadsDetails] = useQuery(queries.pageReads());
  const [highlights, highlightsDetails] = useQuery(queries.highlights());
  const [lookups, lookupsDetails] = useQuery(queries.lookups());
  const { goal, isPending: isPendingGoal } = useReadingGoal();
  const { hide: hideShortSessions } = useHideShortSessions();
  const status = useZeroStatus(books.length > 0, booksDetails, pageReadsDetails, highlightsDetails, lookupsDetails);
  // Days and sessions are worked out here from every page visit the devices recorded.
  const countedReads = useMemo(
    () => (hideShortSessions ? withoutShortSessions(pageReads) : pageReads),
    [pageReads, hideShortSessions],
  );
  const days = useMemo(() => bookDays(countedReads, goal.day_starts_at), [countedReads, goal.day_starts_at]);
  const sessions = useMemo(() => readingSessions(countedReads), [countedReads]);
  return {
    books,
    /** The page visits reading time counts. */
    reads: countedReads,
    days,
    sessions,
    highlights,
    lookups,
    goal,
    ...status,
    isPending: status.isPending || isPendingGoal,
  };
}

const CHART_DAYS = 90;
const STREAK_DAYS = 365;

export type TReadingSummary = {
  todaySeconds: number;
  weekSeconds: number;
  totalSeconds: number;
  streak: number;
  finishedThisYear: number;
  finished: number;
  /** The last 90 days, oldest first. */
  chartDays: TReadingDay[];
  /** The last 365 days, oldest first, for the streak calendar. */
  streakDays: TReadingDay[];
};

export function useReadingSummary(
  books: readonly TBookRow[],
  days: readonly TReadingDay[],
  goal: TReadingGoal,
): TReadingSummary {
  return useMemo(() => {
    const now = Date.now();
    const today = readingDate(now, goal.day_starts_at);
    const totals = secondsByDay(days);
    const year = new Date(now).getFullYear();
    const streakDays = lastDays(totals, today, STREAK_DAYS);
    const finished = books.filter((book) => book.status === "finished");
    return {
      todaySeconds: totals.get(dayKey(today)) ?? 0,
      weekSeconds: streakDays.slice(-7).reduce((sum, d) => sum + d.seconds, 0),
      totalSeconds: days.reduce((sum, d) => sum + d.seconds, 0),
      streak: readingStreak(totals, today, goal.daily_minutes * 60),
      finishedThisYear: finished.filter((book) => book.finished_at && new Date(book.finished_at).getFullYear() === year)
        .length,
      finished: finished.length,
      chartDays: streakDays.slice(-CHART_DAYS),
      streakDays,
    };
  }, [books, days, goal.day_starts_at, goal.daily_minutes]);
}

/** Whether a looked-up word is a card already, by its dictionary headword or the word as read. */
export function useIsCard() {
  const [cards] = useQuery(queries.cards());
  return useMemo(() => {
    const fronts = new Set(cards.map((card) => card.front.trim().toLowerCase()));
    return (lookup: TLookup) =>
      [lookup.headword, lookup.word].some((word) => word && fronts.has(word.trim().toLowerCase()));
  }, [cards]);
}

/** One book and everything recorded about it, newest first. */
export function useBookReading(id: string) {
  const reading = useReading();
  const book = reading.books.find((b) => b.id === id);
  const days = useMemo(
    () => reading.days.filter((d) => d.book_id === id).sort((a, b) => b.day.localeCompare(a.day)),
    [reading.days, id],
  );
  const reads = useMemo(() => reading.reads.filter((r) => r.book_id === id), [reading.reads, id]);
  const sessions = useMemo(() => reading.sessions.filter((s) => s.book_id === id), [reading.sessions, id]);
  const highlights = useMemo(
    () => reading.highlights.filter((h) => h.book_id === id).sort((a, b) => b.highlighted_at - a.highlighted_at),
    [reading.highlights, id],
  );
  const words = useMemo(
    () => reading.lookups.filter((l) => l.book_id === id).sort((a, b) => b.looked_up_at - a.looked_up_at),
    [reading.lookups, id],
  );
  return { ...reading, book, reads, days, sessions, highlights, words };
}
