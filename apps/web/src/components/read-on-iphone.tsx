import type { TReaderLogin } from "@lexeme/contracts";
import { SmartphoneIcon } from "lucide-react";
import { useState } from "react";

import { CopyField } from "@/components/access/copy-field";
import { RevokeButton } from "@/components/access/revoke-button";
import { LoadError } from "@/components/load-error";
import { SectionTitle } from "@/components/section-title";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { Label } from "@/components/ui/label";
import { useCreateReaderLogin, useDeleteReaderLogin, useReaderLogin } from "@/hooks/data/use-reader-login";
import { formatAgo } from "@/lib/relative-day";

const READEST_URL = "https://apps.apple.com/app/id6738622779";

export function ReadOnIphone() {
  const query = useReaderLogin();
  const remove = useDeleteReaderLogin();
  const [isOpen, setIsOpen] = useState(false);
  const login = query.data?.login;

  return (
    <section className="flex flex-col gap-3">
      <SectionTitle title="Read on iPhone" />
      {query.isError ? (
        <LoadError error={query.error} onRetry={() => query.refetch()} />
      ) : (
        <div className="flex items-center gap-3 rounded-xl border px-4 py-3">
          <SmartphoneIcon className="size-5 shrink-0 text-muted-foreground" />
          <div className="flex-1 min-w-0 flex flex-col gap-0.5">
            <span className="font-medium">Readest</span>
            <span className="text-xs text-muted-foreground">
              {login ? <LoginStatus login={login} /> : "Read sent books on your phone and keep your place in sync."}
            </span>
          </div>
          <Button
            variant="outline"
            size="sm"
            className="shrink-0"
            disabled={query.isPending}
            onClick={() => setIsOpen(true)}
          >
            {login ? "New password" : "Set up"}
          </Button>
          {login && (
            <RevokeButton
              title="Disconnect Readest"
              description="Readest can't download your books or sync your place until you set it up again."
              actionLabel="Disconnect"
              onRevoke={() => remove.mutateAsync()}
            />
          )}
        </div>
      )}
      <Dialog open={isOpen} onOpenChange={setIsOpen}>
        <DialogContent className="sm:max-w-md" showCloseButton={false}>
          <SetupFlow hasLogin={!!login} onDone={() => setIsOpen(false)} />
        </DialogContent>
      </Dialog>
    </section>
  );
}

function LoginStatus({ login }: { login: TReaderLogin }) {
  if (!login.last_used_at) return "Set up, not used yet";
  return `Last used ${formatAgo(login.last_used_at)}`;
}

function SetupFlow({ hasLogin, onDone }: { hasLogin: boolean; onDone: () => void }) {
  const create = useCreateReaderLogin();
  if (create.data) return <SetupSteps login={create.data.login} password={create.data.password} onDone={onDone} />;

  return (
    <>
      <DialogHeader>
        <DialogTitle>{hasLogin ? "New password for Readest" : "Set up Readest"}</DialogTitle>
        <DialogDescription>
          {hasLogin ? (
            "The password Readest uses now stops working. You'll enter the new one in Readest."
          ) : (
            <>
              Install{" "}
              <a className="underline underline-offset-3" href={READEST_URL} target="_blank" rel="noreferrer">
                Readest
              </a>{" "}
              on your iPhone, then create a password for it here.
            </>
          )}
        </DialogDescription>
      </DialogHeader>
      {create.error && <p className="text-sm text-destructive">{create.error.message}</p>}
      <DialogFooter>
        <Button variant="outline" onClick={onDone}>
          Cancel
        </Button>
        <Button isPending={create.isPending} onClick={() => create.mutate()}>
          Create password
        </Button>
      </DialogFooter>
    </>
  );
}

function SetupSteps({ login, password, onDone }: { login: TReaderLogin; password: string; onDone: () => void }) {
  const fields = [
    { label: "Address", value: login.address },
    { label: "Username", value: login.username },
    { label: "Password", value: password },
  ];
  return (
    <>
      <DialogHeader>
        <DialogTitle>Connect Readest</DialogTitle>
        <DialogDescription>Use these in both steps. The password won&apos;t be shown again.</DialogDescription>
      </DialogHeader>
      <div className="flex flex-col gap-3">
        {fields.map((field) => (
          <div key={field.label} className="flex flex-col gap-1.5">
            <Label>{field.label}</Label>
            <CopyField value={field.value} layout="wrap" />
          </div>
        ))}
      </div>
      <ol className="list-decimal pl-5 flex flex-col gap-1.5 text-sm text-muted-foreground">
        <li>In Readest, add an OPDS catalog with these details and download your book from it.</li>
        <li>
          In Readest&apos;s settings, open Integrations, then KOReader Sync. Connect with the same details and set
          Checksum Method to File Content.
        </li>
      </ol>
      <DialogFooter>
        <Button onClick={onDone}>Done</Button>
      </DialogFooter>
    </>
  );
}
