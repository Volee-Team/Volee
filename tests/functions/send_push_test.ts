// send-push against a fake APNs. Rules (supabase/functions/send-push/index.ts):
// - Only a server holding PUSH_SHARED_SECRET or a signed-in user may push.
// - A signed-in user may send only the three score notices, to the other
//   player of a challenge they share, with no custom data or badge.
// - Every push goes to APNs with a valid ES256 token for our team and topic.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { calls, json, loadFunction, route, type Route, test } from "./harness.ts";

const keys = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", keys.privateKey));
const P8 = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...pkcs8))}\n-----END PRIVATE KEY-----`;
const APNS_ENV = { APPLE_KEY_ID: "KEYID12345", APPLE_TEAM_ID: "TEAMID1234", APPLE_BUNDLE_ID: "com.test.volee", APPLE_P8_KEY: P8 };
const SECRET = "shared-secret-for-tests";

const handler = await loadFunction("send-push", { ...APNS_ENV, PUSH_SHARED_SECRET: SECRET });

const ME = "11111111-1111-4111-8111-111111111111";
const THEM = "22222222-2222-4222-8222-222222222222";

const user = (id: string | null): Route => ({
  method: "GET", path: "/auth/v1/user",
  respond: () => id ? json({ id, aud: "authenticated" }) : json({ msg: "invalid JWT" }, 401),
});
const tokens = (list: string[]): Route => ({
  method: "GET", path: "/rest/v1/push_tokens", respond: () => json(list.map((token) => ({ token }))),
});
const shared = (rows: number): Route => ({
  method: "GET", path: "/rest/v1/challenges", respond: () => json(Array.from({ length: rows }, () => ({ id: "c" }))),
});
const apns = (status = 200): Route => ({
  method: "POST", path: /^api\.push\.apple\.com\/3\/device\//,
  respond: () => new Response(status === 200 ? "" : '{"reason":"BadDeviceToken"}', { status }),
});
const pushes = () => calls.filter((c) => c.url.host === "api.push.apple.com");

const req = (body: unknown, headers: Record<string, string>) =>
  new Request("https://fn.test/", { method: "POST", headers: { "content-type": "application/json", ...headers }, body: JSON.stringify(body) });
const notice = { recipientUserId: THEM, title: "Score to Confirm", body: "Confirm the score." };

const b64url = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));

test("no secret and no session: refused, nothing sent", async () => {
  for (const headers of [{}, { "x-push-secret": "wrong" }, { "x-push-secret": "" }, { Authorization: "Basic abc" }] as Record<string, string>[]) {
    route(tokens(["t1"]), apns());
    assertEquals((await handler(req(notice, headers))).status, 401, JSON.stringify(headers));
    assertEquals(pushes().length, 0);
  }
});

test("the anon key (no user) is refused", async () => {
  route(user(null), tokens(["t1"]), apns());
  assertEquals((await handler(req(notice, { Authorization: "Bearer anon-key-for-tests" }))).status, 401);
  assertEquals(pushes().length, 0);
});

test("server caller: every token gets a push with a valid APNs token", async () => {
  route(tokens(["tokA", "tokB"]), apns());
  const r = await handler(req({ recipientUserId: THEM, title: "New Challenge!", body: "Ace challenged you", data: { type: "challenge", aps: { badge: 99 } }, badge: 3 }, { "x-push-secret": SECRET }));
  assertEquals([r.status, await r.json()], [200, { sent: 2, total: 2 }]);
  assertEquals(pushes().map((p) => p.url.pathname), ["/3/device/tokA", "/3/device/tokB"]);
  const p = pushes()[0];
  assertEquals(p.headers.get("apns-topic"), "com.test.volee");
  assertEquals(p.headers.get("apns-push-type"), "alert");
  const payload = JSON.parse(p.body);
  assertEquals(payload.aps, { alert: { title: "New Challenge!", body: "Ace challenged you" }, sound: "default", badge: 3 });
  assertEquals(payload.type, "challenge");

  const jwt = p.headers.get("authorization")!.replace(/^bearer /, "");
  const [h, c, s] = jwt.split(".");
  assertEquals(JSON.parse(new TextDecoder().decode(b64url(h))), { alg: "ES256", kid: "KEYID12345" });
  const claims = JSON.parse(new TextDecoder().decode(b64url(c)));
  assertEquals(claims.iss, "TEAMID1234");
  assert(Math.abs(claims.iat - Date.now() / 1000) < 60);
  assert(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, keys.publicKey, b64url(s), new TextEncoder().encode(`${h}.${c}`)), "APNs JWT signature");
});

test("a failed token doesn't stop the others and isn't counted", async () => {
  let n = 0;
  route(tokens(["bad", "good"]), { method: "POST", path: /^api\.push\.apple\.com/, respond: () => new Response("", { status: n++ === 0 ? 400 : 200 }) });
  assertEquals(await (await handler(req(notice, { "x-push-secret": SECRET }))).json(), { sent: 1, total: 2 });
});

test("no tokens: nothing sent", async () => {
  route(tokens([]));
  assertEquals(await (await handler(req(notice, { "x-push-secret": SECRET }))).json(), { sent: 0, reason: "no_tokens" });
});

test("signed-in player: a score notice to their opponent goes out without data or badge", async () => {
  route(user(ME), shared(1), tokens(["tokA"]), apns());
  const r = await handler(req({ ...notice, data: { type: "phish", url: "https://evil" }, badge: 9 }, { Authorization: "Bearer USERJWT" }));
  assertEquals([r.status, await r.json()], [200, { sent: 1, total: 1 }]);
  assertEquals(JSON.parse(pushes()[0].body), { aps: { alert: { title: "Score to Confirm", body: "Confirm the score." }, sound: "default" } });
  const q = calls.find((c) => c.url.pathname === "/rest/v1/challenges")!.url.searchParams;
  assertEquals(q.get("or"), `(and(from_user.eq.${ME},to_user.eq.${THEM}),and(from_user.eq.${THEM},to_user.eq.${ME}))`);
  // Only a match that's on (or done): a pending or declined challenge doesn't count.
  assertEquals(q.get("status"), "in.(accepted,scheduled,score_pending,completed)");
});

test("signed-in player: anything else is refused before APNs", async () => {
  const cases: [string, unknown, Route[]][] = [
    ["custom title", { ...notice, title: "You won a prize" }, [shared(1)]],
    ["long body", { ...notice, body: "x".repeat(201) }, [shared(1)]],
    ["to themselves", { ...notice, recipientUserId: ME }, [shared(1)]],
    ["no shared challenge", notice, [shared(0)]],
    ["challenge lookup fails", notice, [{ method: "GET", path: "/rest/v1/challenges", respond: () => json({ message: "x" }, 500) }]],
  ];
  for (const [name, body, extra] of cases) {
    route(user(ME), ...extra, tokens(["tokA"]), apns());
    assertEquals((await handler(req(body, { Authorization: "Bearer USERJWT" }))).status, 403, name);
    assertEquals(pushes().length, 0, name);
  }
});

test("bad requests", async () => {
  route(tokens(["t"]), apns());
  assertEquals((await handler(req({ ...notice, recipientUserId: "not-a-uuid" }, { "x-push-secret": SECRET }))).status, 400);
  assertEquals((await handler(req({ recipientUserId: THEM, title: "t" }, { "x-push-secret": SECRET }))).status, 400);
  assertEquals((await handler(new Request("https://fn.test/"))).status, 405);
  assertEquals(pushes().length, 0);
  Deno.env.delete("APPLE_P8_KEY");
  try {
    assertEquals((await handler(req(notice, { "x-push-secret": SECRET }))).status, 500);
  } finally {
    Deno.env.set("APPLE_P8_KEY", P8);
  }
});
