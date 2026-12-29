type TBookProgress = { status: string; progress: number | null; finished_at: Date | null };

/** What a book's row says once it was read to `progress` at `readAt`. A finished book stays finished, as far as it was read. */
export function progressAfterReading(book: TBookProgress | undefined, progress: number, readAt: Date) {
  const isFinished = progress >= 1 || book?.status === "finished";
  return {
    progress: isFinished ? Math.max(progress, book?.progress ?? 0) : progress,
    status: isFinished ? "finished" : (book?.status ?? "reading"),
    finished_at: isFinished ? (book?.finished_at ?? readAt) : null,
    last_read_at: readAt,
  };
}
