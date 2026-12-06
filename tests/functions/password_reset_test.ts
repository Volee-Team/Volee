// password-reset: username -> reset email -> 6-digit code -> new password.
// Rules (supabase/functions/password-reset/index.ts, CLAUDE.md Forgot
// Password): the email never reaches the client; an unknown username looks
// the same as a real one; a new password signs out every other session.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { calls, json, loadFunction, post, route, type Route, test } from "./harness.ts";

const handler = await loadFunction("password-reset");
const EMAIL = "real.person@example.com";
const NEW_PW = "longenough"; // 10 characters; the rule is 8 or more

const lookup = (email: string | null): Route => ({
  method: "POST", path: "/rest/v1/rpc/get_email_for_username", respond: () => json(email),
});
const ok = (path: string, method = "POST", body: unknown = {}): Route => ({ method, path, respond: () => json(body) });
const status = (path: string, s: number, method = "POST"): Route => ({ method, path, respond: () => json({ msg: "x" }, s) });
const outbound = (p: string) => calls.filter((c) => c.url.pathname.endsWith(p));

test("request: real and unknown usernames get the same answer", async () => {
  route(lookup(EMAIL), ok("/auth/v1/recover"));
  const real = await handler(post({ action: "request", username: "ace" }));
  assertEquals(outbound("/auth/v1/recover").length, 1);
  assertEquals(JSON.parse(outbound("/auth/v1/recover")[0].body), { email: EMAIL });
  route(lookup(null));
  const unknown = await handler(post({ action: "request", username: "nobody" }));
  assertEquals(outbound("/auth/v1/recover").length, 0, "no email for an unknown name");
  assertEquals([real.status, await real.text()], [unknown.status, await unknown.text()]);
});

test("request: the email never appears in a response", async () => {
  for (const s of [200, 400, 429, 500]) {
    route(lookup(EMAIL), status("/auth/v1/recover", s));
    const r = await handler(post({ action: "request", username: "ace" }));
    assert(!(await r.text()).includes(EMAIL), `leaked on recover ${s}`);
  }
});

test("request: Auth rate limiting comes back as 429", async () => {
  route(lookup(EMAIL), status("/auth/v1/recover", 429));
  assertEquals((await handler(post({ action: "request", username: "ace" }))).status, 429);
});

const complete = (extra: Record<string, unknown> = {}) =>
  post({ action: "complete", username: "ace", code: "123456", newPassword: NEW_PW, ...extra });

test("complete: right code sets the password with that session, then signs out everywhere", async () => {
  route(lookup(EMAIL), ok("/auth/v1/verify", "POST", { access_token: "RECOVERY" }),
    ok("/auth/v1/user", "PUT"), ok("/auth/v1/logout"));
  const r = await handler(complete());
  assertEquals([r.status, await r.json()], [200, { ok: true }]);
  assertEquals(JSON.parse(outbound("/auth/v1/verify")[0].body), { type: "recovery", email: EMAIL, token: "123456" });
  const put = outbound("/auth/v1/user")[0];
  assertEquals(put.headers.get("authorization"), "Bearer RECOVERY");
  assertEquals(JSON.parse(put.body), { password: NEW_PW });
  const logout = outbound("/auth/v1/logout")[0];
  assertEquals(logout.url.searchParams.get("scope"), "global");
  assertEquals(logout.headers.get("authorization"), "Bearer RECOVERY");
});

test("complete: wrong code and unknown username give the same answer, and nothing changes", async () => {
  route(lookup(EMAIL), status("/auth/v1/verify", 403));
  const wrong = await handler(complete());
  assertEquals(outbound("/auth/v1/user").length, 0);
  route(lookup(null));
  const unknown = await handler(complete());
  assertEquals(calls.filter((c) => c.url.pathname.startsWith("/auth")).length, 0);
  assertEquals([wrong.status, await wrong.text()], [400, await unknown.text()]);
});

test("complete: Auth rate limiting on the code check comes back as 429", async () => {
  route(lookup(EMAIL), status("/auth/v1/verify", 429));
  assertEquals((await handler(complete())).status, 429);
  assertEquals(outbound("/auth/v1/user").length, 0);
});

test("complete: short code or short password is refused before Auth is asked", async () => {
  for (const extra of [{ code: "12345" }, { code: "" }, { newPassword: NEW_PW.slice(0, 7) }, { newPassword: undefined }]) {
    route(lookup(EMAIL));
    assertEquals((await handler(complete(extra))).status, 400, JSON.stringify(extra));
    assertEquals(calls.filter((c) => c.url.pathname.startsWith("/auth")).length, 0);
  }
});

test("complete: a weak password is reported as weak, without the email", async () => {
  route(lookup(EMAIL), ok("/auth/v1/verify", "POST", { access_token: "RECOVERY" }),
    { method: "PUT", path: "/auth/v1/user", respond: () => json({ msg: "Password should be stronger" }, 422) });
  const r = await handler(complete());
  const body = await r.text();
  assertEquals(r.status, 400);
  assert(body.includes("stronger"));
  assert(!body.includes(EMAIL));
  assertEquals(outbound("/auth/v1/logout").length, 0, "no sign-out when nothing changed");
});

test("bad input is refused before any lookup", async () => {
  for (const body of ["not json", {}, { action: "request", username: "a@b.com" }, { action: "request", username: "x".repeat(65) }]) {
    route();
    const r = await handler(post(body));
    assertEquals(r.status, 400, JSON.stringify(body));
    assertEquals(calls.length, 0);
  }
  route(lookup(EMAIL));
  assertEquals((await handler(post({ action: "other", username: "ace" }))).status, 400);
  route();
  assertEquals((await handler(new Request("https://fn.test/"))).status, 405);
});
