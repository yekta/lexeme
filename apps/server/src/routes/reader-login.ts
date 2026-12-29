import type { TReaderLogin } from "@lexeme/contracts";
import { Hono } from "hono";

import { requireUserId } from "../http.ts";
import { createReaderLogin, deleteReaderLogin, findReaderLogin } from "../reader-login.ts";
import { READER_URL } from "../urls.ts";

async function present(userId: string): Promise<TReaderLogin | null> {
  const login = await findReaderLogin(userId);
  if (!login) return null;
  return {
    address: READER_URL,
    username: login.username,
    last_used_at: login.last_used_at?.toISOString() ?? null,
    created_at: login.created_at.toISOString(),
  };
}

/** The web app: the login Readest uses, one per account. */
export const readerLoginRoutes = new Hono()
  .get("/", async (c) => c.json({ login: await present(await requireUserId(c)) }))
  .post("/", async (c) => {
    const userId = await requireUserId(c);
    const password = await createReaderLogin(userId);
    return c.json({ login: await present(userId), password });
  })
  .delete("/", async (c) => {
    await deleteReaderLogin(await requireUserId(c));
    return c.json({ ok: true as const });
  });
