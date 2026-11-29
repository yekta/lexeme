import { useDeferredValue, useMemo, useState } from "react";

export type TListSearch<T> = {
  query: string;
  setQuery: (query: string) => void;
  matches: T[];
};

/** Lowercased with accents removed, so "cafe" finds "Café". */
export function normalizeForSearch(text: string) {
  return text.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();
}

/** Items whose text contains every word of the query, in any order. Keep `getText` stable with `useCallback`. */
export function useListSearch<T>(items: T[], getText: (item: T) => (string | null | undefined)[]): TListSearch<T> {
  const [query, setQuery] = useState("");
  const deferredQuery = useDeferredValue(query);
  const haystacks = useMemo(
    () => items.map((item) => normalizeForSearch(getText(item).filter(Boolean).join("\n"))),
    [items, getText],
  );
  const matches = useMemo(() => {
    const terms = normalizeForSearch(deferredQuery).split(/\s+/).filter(Boolean);
    if (terms.length === 0) return items;
    return items.filter((_, i) => terms.every((term) => haystacks[i].includes(term)));
  }, [items, haystacks, deferredQuery]);
  return { query, setQuery, matches };
}
