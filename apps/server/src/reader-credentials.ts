import { createHash, randomInt } from "node:crypto";

/** No 0/o, 1/i/l: the password may be read off one screen and typed on another. */
const PASSWORD_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789";
const PASSWORD_GROUPS = 4;
const GROUP_CHARS = 4;

export function newReaderPassword() {
  const group = () =>
    Array.from({ length: GROUP_CHARS }, () => PASSWORD_ALPHABET[randomInt(PASSWORD_ALPHABET.length)]).join("");
  return Array.from({ length: PASSWORD_GROUPS }, group).join("-");
}

/** What KOReader's sync protocol sends in place of a password. */
export function syncKeyOf(password: string) {
  return createHash("md5").update(password).digest("hex");
}

export type TReaderCredentials = { username: string; syncKey: string };

/** The login in a request, as KOReader's sync protocol sends it or as HTTP Basic. */
export function readerCredentials(headers: Headers): TReaderCredentials | undefined {
  const username = headers.get("x-auth-user");
  const syncKey = headers.get("x-auth-key");
  if (username && syncKey) return { username, syncKey: syncKey.toLowerCase() };

  const basic = /^Basic\s+(\S+)$/i.exec(headers.get("authorization") ?? "")?.[1];
  if (!basic) return undefined;
  const decoded = Buffer.from(basic, "base64").toString("utf8");
  const colon = decoded.indexOf(":");
  if (colon <= 0) return undefined;
  return { username: decoded.slice(0, colon), syncKey: syncKeyOf(decoded.slice(colon + 1)) };
}
