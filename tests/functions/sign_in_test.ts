// sign-in: username + password -> session tokens, never the email.
// Rules (supabase/functions/sign-in/index.ts header, CLAUDE.md Auth):
// unknown user and wrong password look identical; the email never leaves.
import { assertEquals, assert } from "jsr:@std/assert@1";
import { calls, json, loadFunction, post, route } from "./harness.ts";

const handler = await loadFunction("sign-in");
const EMAIL = "real.person@example.com";

const lookup = (email: string | null) => ({
  method: "POST", path: "/rest/v1/rpc/get_email_for_username",
  respond: () => json(email),
});
const token = (status: number) => ({
  method: "POST", path: "/auth/v1/token",
  respond: () => status === 200
    ? json({ access_token: "AT", refresh_token: "RT", user: { email: EMAIL } })
    : json({ error: "invalid_grant" }, status),
});

Deno.test("right password returns only the two tokens", async () => {
  route(lookup(EMAIL), token(200));
  const r = await handler(post({ username: "ace", password: "pw" }));
  assertEquals(r.status, 200);
  assertEquals(await r.json(), { access_token: "AT", refresh_token: "RT" });
});

Deno.test("unknown user and wrong password give the same answer", async () => {
  route(lookup(null), token(400));
  const unknown = await handler(post({ username: "nobody", password: "pw" }));
  route(lookup(EMAIL), token(400));
  const wrong = await handler(post({ username: "ace", password: "bad" }));
  assertEquals(unknown.status, 400);
  assertEquals(wrong.status, 400);
  assertEquals(await unknown.text(), await wrong.text());
});

Deno.test("the email never appears in any response", async () => {
  for (const status of [200, 400, 429, 500]) {
    route(lookup(EMAIL), token(status));
    const r = await handler(post({ username: "ace", password: "pw" }));
    assert(!(await r.text()).includes(EMAIL), `leaked on auth ${status}`);
  }
  route({ method: "POST", path: "/rest/v1/rpc/get_email_for_username", respond: () => json({ message: EMAIL }, 500) });
  const r = await handler(post({ username: "ace", password: "pw" }));
  assertEquals(r.status, 500);
  assert(!(await r.text()).includes(EMAIL), "leaked on lookup error");
});

Deno.test("lookup uses the service role, the password check uses the anon key", async () => {
  route(lookup(EMAIL), token(200));
  await handler(post({ username: "ace", password: "pw" }));
  const rpc = calls.find((c) => c.url.pathname.endsWith("get_email_for_username"))!;
  const tok = calls.find((c) => c.url.pathname.endsWith("/auth/v1/token"))!;
  assertEquals(rpc.headers.get("apikey"), "service-role-key-for-tests");
  assertEquals(JSON.parse(rpc.body), { p_username: "ace" });
  assertEquals(tok.headers.get("apikey"), "anon-key-for-tests");
  assertEquals(JSON.parse(tok.body), { email: EMAIL, password: "pw" });
});

Deno.test("Auth rate limiting comes back as 429", async () => {
  route(lookup(EMAIL), token(429));
  assertEquals((await handler(post({ username: "ace", password: "pw" }))).status, 429);
});

Deno.test("bad input is refused before any lookup", async () => {
  for (const body of [
    "not json", {}, { username: "ace" }, { password: "pw" }, { username: "  ", password: "pw" },
    { username: "a@b.com", password: "pw" }, { username: "x".repeat(65), password: "pw" },
  ]) {
    route();
    const r = await handler(post(body));
    assertEquals(r.status, 400, JSON.stringify(body));
    assertEquals(calls.length, 0, `looked up ${JSON.stringify(body)}`);
  }
  route();
  assertEquals((await handler(new Request("https://fn.test/"))).status, 405);
});
