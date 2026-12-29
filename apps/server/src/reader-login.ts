import { readerLogins, user } from "@lexeme/db";
import { and, eq, isNull, lt, or } from "drizzle-orm";

import { db } from "./db.ts";
import { newReaderPassword, syncKeyOf, type TReaderCredentials } from "./reader-credentials.ts";
import { hashToken } from "./tokens.ts";

const LAST_USED_INTERVAL_MS = 60_000;

/** The account a login belongs to; its username is the account's email. */
export async function authenticateReader({ username, syncKey }: TReaderCredentials) {
  const [login] = await db
    .select({ user_id: readerLogins.user_id })
    .from(readerLogins)
    .innerJoin(user, eq(user.id, readerLogins.user_id))
    .where(and(eq(user.email, username.trim().toLowerCase()), eq(readerLogins.key_hash, hashToken(syncKey))));
  if (!login) return undefined;

  const staleBefore = new Date(Date.now() - LAST_USED_INTERVAL_MS);
  await db
    .update(readerLogins)
    .set({ last_used_at: new Date() })
    .where(
      and(
        eq(readerLogins.user_id, login.user_id),
        or(isNull(readerLogins.last_used_at), lt(readerLogins.last_used_at, staleBefore)),
      ),
    );
  return login.user_id;
}

export async function findReaderLogin(userId: string) {
  const [login] = await db
    .select({ username: user.email, last_used_at: readerLogins.last_used_at, created_at: readerLogins.created_at })
    .from(readerLogins)
    .innerJoin(user, eq(user.id, readerLogins.user_id))
    .where(eq(readerLogins.user_id, userId));
  return login;
}

/** Makes the account's login, replacing the one it had. The password isn't kept. */
export async function createReaderLogin(userId: string) {
  const password = newReaderPassword();
  const fresh = { key_hash: hashToken(syncKeyOf(password)), last_used_at: null, created_at: new Date() };
  await db
    .insert(readerLogins)
    .values({ user_id: userId, ...fresh })
    .onConflictDoUpdate({ target: readerLogins.user_id, set: fresh });
  return password;
}

export async function deleteReaderLogin(userId: string) {
  await db.delete(readerLogins).where(eq(readerLogins.user_id, userId));
}
