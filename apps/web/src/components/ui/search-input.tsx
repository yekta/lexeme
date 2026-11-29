import { SearchIcon, XIcon } from "lucide-react";
import { useRef } from "react";

import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { cn } from "@/lib/utils";

export function SearchInput({
  value,
  onValueChange,
  placeholder,
  className,
}: {
  value: string;
  onValueChange: (value: string) => void;
  placeholder: string;
  className?: string;
}) {
  const inputRef = useRef<HTMLInputElement>(null);
  const hasValue = value !== "";

  const clear = () => {
    onValueChange("");
    inputRef.current?.focus();
  };

  return (
    <div className={cn("relative flex w-full items-stretch", className)}>
      <div className="pointer-events-none absolute inset-y-0 left-0 flex items-center pl-3 text-muted-foreground">
        <SearchIcon className="size-4" />
      </div>
      <Input
        ref={inputRef}
        type="search"
        value={value}
        onChange={(e) => onValueChange(e.target.value)}
        onKeyDown={(e) => {
          if (e.key !== "Escape" || !hasValue) return;
          e.preventDefault();
          clear();
        }}
        aria-label={placeholder}
        placeholder={placeholder}
        autoCapitalize="off"
        autoCorrect="off"
        autoComplete="off"
        spellCheck={false}
        className="pl-9 pr-11 [&::-webkit-search-cancel-button]:appearance-none"
      />
      <div className="pointer-events-none absolute inset-y-0 right-0 flex items-center overflow-hidden p-1">
        <Button
          type="button"
          aria-label="Clear search"
          data-has-value={hasValue || undefined}
          disabled={!hasValue}
          onClick={clear}
          variant="ghost"
          size="icon"
          className="pointer-events-auto size-8.5 rounded-md text-muted-more-foreground translate-x-[calc(100%+0.25rem)] transition-transform data-has-value:translate-x-0"
        >
          <XIcon className="size-4" />
        </Button>
      </div>
    </div>
  );
}
