import { SearchXIcon } from "lucide-react";
import type { ReactNode } from "react";

import { LoadError } from "@/components/load-error";
import { Navbar } from "@/components/navbar";
import { Page } from "@/components/page";
import { RequireIdentity } from "@/components/require-identity";
import { SectionEmpty } from "@/components/section-empty";
import { SectionTitle } from "@/components/section-title";
import { SettlingSkeleton } from "@/components/settling-skeleton";
import { SearchInput } from "@/components/ui/search-input";
import type { TListSearch } from "@/hooks/use-list-search";

/** A full list behind a "See all" on the reading screens. */
export function ReadingListPage<T>({
  navTitle,
  title,
  count,
  search,
  backHref,
  isError,
  error,
  onRetry,
  children,
}: {
  navTitle: string;
  title: string;
  count: number;
  search?: TListSearch<T> & { placeholder: string };
  backHref: string;
  isError: boolean;
  error: Error | undefined;
  onRetry: () => void;
  children: ReactNode;
}) {
  return (
    <Page title={navTitle} backHref={backHref} className="gap-3">
      {isError ? (
        <LoadError error={error} onRetry={onRetry} />
      ) : (
        <>
          <SectionTitle title={title} count={count} />
          {count > 0 && (search ? <SearchableList search={search}>{children}</SearchableList> : children)}
        </>
      )}
    </Page>
  );
}

function SearchableList<T>({
  search,
  children,
}: {
  search: TListSearch<T> & { placeholder: string };
  children: ReactNode;
}) {
  return (
    <>
      <SearchInput value={search.query} onValueChange={search.setQuery} placeholder={search.placeholder} />
      {search.matches.length > 0 ? (
        children
      ) : (
        <SectionEmpty
          icon={<SearchXIcon />}
          title="No matches"
          description={`Nothing here matches "${search.query.trim()}".`}
        />
      )}
    </>
  );
}

export function ReadingRoute({ children }: { children: ReactNode }) {
  return (
    <RequireIdentity
      fallback={
        <SettlingSkeleton>
          <Navbar />
        </SettlingSkeleton>
      }
    >
      {children}
    </RequireIdentity>
  );
}
