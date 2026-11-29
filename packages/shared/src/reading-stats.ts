import type { TPositionUnit } from "./position-unit.ts";

/**
 * One visit to a page, as KOReader records it: when it started and how long it
 * stayed open, and the Kindle locations the page covered when the device knows them.
 */
export type TPageRead = {
  book_id: string;
  page: number;
  started_at: number;
  seconds: number;
  location?: number | null;
  end_location?: number | null;
};

/** Reading time on one local calendar day. */
export type TReadingDay = { day: string; seconds: number };

export type TBookDay = TReadingDay & { book_id: string; pages: number };

export const DEFAULT_DAILY_GOAL_MINUTES = 15;
/** Minutes past midnight a reading day starts at, unless the user moves it. */
export const DEFAULT_DAY_STARTS_AT = 0;

/** A pause between page turns longer than this ends a reading session. */
export const SESSION_GAP_SECONDS = 10 * 60;

/** One sitting with a book: first page turn to last, with time spent, and pages and locations seen. */
export type TReadingSession = {
  book_id: string;
  started_at: number;
  ended_at: number;
  seconds: number;
  pages: number;
  /** Null when some page's locations aren't known. */
  locations: number | null;
};

/** YYYY-MM-DD for a local date. */
export function dayKey(date: Date): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

/** The calendar date a moment counts toward, when days start `dayStartsAt` minutes past midnight. */
export function readingDate(time: number, dayStartsAt = DEFAULT_DAY_STARTS_AT): Date {
  return new Date(time - dayStartsAt * 60_000);
}

/** Time and distinct pages per book per reading day. */
export function bookDays(reads: readonly TPageRead[], dayStartsAt = DEFAULT_DAY_STARTS_AT): TBookDay[] {
  const byKey = new Map<string, TBookDay & { pageSet: Set<number> }>();
  for (const read of reads) {
    const day = dayKey(readingDate(read.started_at, dayStartsAt));
    const key = `${read.book_id}|${day}`;
    let entry = byKey.get(key);
    if (!entry) {
      entry = { book_id: read.book_id, day, seconds: 0, pages: 0, pageSet: new Set() };
      byKey.set(key, entry);
    }
    entry.seconds += read.seconds;
    entry.pageSet.add(read.page);
  }
  return [...byKey.values()].map(({ pageSet, ...day }) => ({ ...day, pages: pageSet.size }));
}

/**
 * The Kindle locations a page likely covered, from its place in the book, for a
 * visit recorded without them: what the device works out for visits it recorded
 * before it noted locations.
 */
export function estimatedPageLocations(page: number, totalPages: number, locations: number) {
  if (totalPages <= 0 || page < 1 || locations <= 0) return null;
  const location = Math.floor(((page - 1) / totalPages) * locations) + 1;
  return { location, end_location: Math.max(location + 1, Math.floor((page / totalPages) * locations) + 1) };
}

type TTimedRead = { book_id: string; started_at: number; seconds: number };

/** Page reads grouped into sittings per book, each in the order read. */
function sittings<T extends TTimedRead>(reads: readonly T[], gapSeconds: number): T[][] {
  const sorted = [...reads].sort((a, b) => a.book_id.localeCompare(b.book_id) || a.started_at - b.started_at);
  const groups: T[][] = [];
  let current: T[] = [];
  let endedAt = 0;
  for (const read of sorted) {
    const first = current[0];
    if (!first || first.book_id !== read.book_id || read.started_at - endedAt > gapSeconds * 1000) {
      current = [];
      groups.push(current);
      endedAt = read.started_at;
    }
    current.push(read);
    endedAt = Math.max(endedAt, read.started_at + read.seconds * 1000);
  }
  return groups;
}

/** Page reads grouped into sittings per book, newest first. */
export function readingSessions(reads: readonly TPageRead[], gapSeconds = SESSION_GAP_SECONDS): TReadingSession[] {
  const sessions = sittings(reads, gapSeconds).map((group): TReadingSession => {
    const pages = new Set<number>();
    let locations: Set<number> | null = new Set();
    let seconds = 0;
    let endedAt = 0;
    for (const read of group) {
      seconds += read.seconds;
      endedAt = Math.max(endedAt, read.started_at + read.seconds * 1000);
      pages.add(read.page);
      if (read.location == null || read.end_location == null) {
        locations = null;
        continue;
      }
      if (!locations) continue;
      for (let location = read.location; location < Math.max(read.end_location, read.location + 1); location++) {
        locations.add(location);
      }
    }
    const book_id = group[0]?.book_id ?? "";
    const started_at = group[0]?.started_at ?? 0;
    return { book_id, started_at, ended_at: endedAt, seconds, pages: pages.size, locations: locations?.size ?? null };
  });
  return sessions.sort((a, b) => b.started_at - a.started_at);
}

/** A session shorter than this (opening a book to look something up, say) is a short session. */
export const SHORT_SESSION_SECONDS = 2 * 60;

export function isShortSession(session: { seconds: number }): boolean {
  return session.seconds < SHORT_SESSION_SECONDS;
}

/** The page reads that aren't part of a short session. */
export function withoutShortSessions<T extends TTimedRead>(reads: readonly T[], gapSeconds = SESSION_GAP_SECONDS): T[] {
  return sittings(reads, gapSeconds)
    .filter((group) => !isShortSession({ seconds: group.reduce((sum, read) => sum + read.seconds, 0) }))
    .flat();
}

/** Whether short sessions are left out of reading time and lists, unless the user changes it. */
export const DEFAULT_HIDE_SHORT_SESSIONS = true;

/** Less reading than this gives a speed too noisy to show. */
export const MIN_SPEED_SECONDS = 10 * 60;

/**
 * A book's locations or pages read per hour: each one counted once, however many visits saw it, over
 * the time of the visits. For locations, only visits that know theirs count.
 */
export function readingSpeed(reads: readonly TPageRead[], unit: TPositionUnit): number | null {
  const seen = new Set<number>();
  let seconds = 0;
  for (const read of reads) {
    if (unit === "page") {
      seen.add(read.page);
    } else {
      if (read.location == null || read.end_location == null) continue;
      for (let location = read.location; location < Math.max(read.end_location, read.location + 1); location++) {
        seen.add(location);
      }
    }
    seconds += read.seconds;
  }
  if (seconds < MIN_SPEED_SECONDS) return null;
  return Math.round((seen.size / seconds) * 3600);
}

/** Seconds read per day, across all books. */
export function secondsByDay(days: readonly TReadingDay[]): Map<string, number> {
  const totals = new Map<string, number>();
  for (const day of days) totals.set(day.day, (totals.get(day.day) ?? 0) + day.seconds);
  return totals;
}

/**
 * Consecutive days that reached the goal, counting back from today. Today
 * doesn't break the streak until it's over, so it counts from yesterday until
 * today reaches the goal.
 */
export function readingStreak(totals: Map<string, number>, today: Date, goalSeconds = 1): number {
  const reached = (date: Date) => (totals.get(dayKey(date)) ?? 0) >= goalSeconds;
  const cursor = new Date(today);
  if (!reached(cursor)) cursor.setDate(cursor.getDate() - 1);
  let streak = 0;
  while (reached(cursor)) {
    streak += 1;
    cursor.setDate(cursor.getDate() - 1);
  }
  return streak;
}

/** The last `count` days, oldest first, with what was read on each. */
export function lastDays(totals: Map<string, number>, today: Date, count: number): TReadingDay[] {
  const result: TReadingDay[] = [];
  for (let i = count - 1; i >= 0; i -= 1) {
    const date = new Date(today);
    date.setDate(date.getDate() - i);
    const key = dayKey(date);
    result.push({ day: key, seconds: totals.get(key) ?? 0 });
  }
  return result;
}

/**
 * Seconds read per day where clocks are `utcOffsetMinutes` ahead of UTC, for
 * working out a device's days on a server that runs in UTC.
 */
export function secondsByDayAtOffset(
  reads: readonly { started_at: number; seconds: number }[],
  utcOffsetMinutes: number,
  dayStartsAt = DEFAULT_DAY_STARTS_AT,
): Map<string, number> {
  const totals = new Map<string, number>();
  for (const read of reads) {
    const day = dayKeyAtOffset(read.started_at, utcOffsetMinutes, dayStartsAt);
    totals.set(day, (totals.get(day) ?? 0) + read.seconds);
  }
  return totals;
}

/** YYYY-MM-DD of the reading day `time` falls on, `utcOffsetMinutes` ahead of UTC. */
export function dayKeyAtOffset(time: number, utcOffsetMinutes: number, dayStartsAt = DEFAULT_DAY_STARTS_AT): string {
  return new Date(time + (utcOffsetMinutes - dayStartsAt) * 60_000).toISOString().slice(0, 10);
}

function addDays(day: string, count: number): string {
  const date = new Date(`${day}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + count);
  return date.toISOString().slice(0, 10);
}

/** The `count` days ending on `lastDay`, oldest first, with what was read on each. */
export function daysEndingOn(totals: Map<string, number>, lastDay: string, count: number): TReadingDay[] {
  return Array.from({ length: count }, (_, i) => {
    const day = addDays(lastDay, i - count + 1);
    return { day, seconds: totals.get(day) ?? 0 };
  });
}

const HOUR_MS = 3_600_000;

export type TReadingByHour = { hours: number[]; total_seconds: number; reading_days: number };

/**
 * Seconds read in each hour of the day (`hours[0]` is midnight to 1 AM) on clocks
 * `utcOffsetMinutes` ahead of UTC, from the reading day `sinceDay` on, or all time.
 * A read running past the hour is split between the hours.
 */
export function readingByHour(
  reads: readonly { started_at: number; seconds: number }[],
  utcOffsetMinutes: number,
  dayStartsAt = DEFAULT_DAY_STARTS_AT,
  sinceDay?: string,
): TReadingByHour {
  const hours = Array.from({ length: 24 }, () => 0);
  const days = new Set<string>();
  let total = 0;
  for (const read of reads) {
    const day = dayKeyAtOffset(read.started_at, utcOffsetMinutes, dayStartsAt);
    if (sinceDay && day < sinceDay) continue;
    if (read.seconds <= 0) continue;
    days.add(day);
    total += read.seconds;
    let at = read.started_at + utcOffsetMinutes * 60_000;
    let left = read.seconds * 1000;
    while (left > 0) {
      const part = Math.min(left, HOUR_MS - (((at % HOUR_MS) + HOUR_MS) % HOUR_MS));
      hours[new Date(at).getUTCHours()] += part / 1000;
      at += part;
      left -= part;
    }
  }
  return { hours, total_seconds: total, reading_days: days.size };
}

/** `readingStreak` for days keyed by `dayKeyAtOffset`, ending on `today`. */
export function streakEndingOn(totals: Map<string, number>, today: string, goalSeconds = 1): number {
  const reached = (day: string) => (totals.get(day) ?? 0) >= goalSeconds;
  let day = reached(today) ? today : addDays(today, -1);
  let streak = 0;
  while (reached(day)) {
    streak += 1;
    day = addDays(day, -1);
  }
  return streak;
}

/** "1h 20m", "45m", "0m". */
export function formatReadingTime(seconds: number): string {
  const minutes = Math.round(seconds / 60);
  const hours = Math.floor(minutes / 60);
  if (hours === 0) return `${minutes}m`;
  const rest = minutes % 60;
  return rest ? `${hours}h ${rest}m` : `${hours}h`;
}
