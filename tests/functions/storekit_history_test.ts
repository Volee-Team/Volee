// storekit_history. Rules (supabase/functions/storekit_history/index.ts):
// admins only, checked with the caller's own token; Apple is called with a
// valid App Store Server API token; every page of history comes back.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { calls, json, loadFunction, post, route, type Route } from "./harness.ts";

const keys = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", keys.privateKey));
const P8 = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...pkcs8))}\n-----END PRIVATE KEY-----`;
const handler = await loadFunction("storekit_history", {
  APPLE_IAP_ISSUER_ID: "issuer-uuid", APPLE_IAP_KEY_ID: "IAPKEY1234", APPLE_IAP_P8_KEY: P8, APPLE_BUNDLE_ID: "com.test.volee",
});

const admin = (yes: boolean): Route => ({ method: "POST", path: "/rest/v1/rpc/app_is_admin", respond: () => json(yes) });
const b64url = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
const jws = (payload: unknown) => `e30.${btoa(JSON.stringify(payload)).replace(/=/g, "")}.sig`;
const apple = () => calls.filter((c) => c.url.host === "api.storekit.itunes.apple.com");
const auth = { Authorization: "Bearer caller-jwt" };

Deno.test("not an admin: 403 and Apple is never called", async () => {
  route(admin(false));
  assertEquals((await handler(post({ action: "notifications" }, auth))).status, 403);
  assertEquals((await handler(post({ action: "notifications" }))).status, 403);
  assertEquals(apple().length, 0);
  const rpc = calls.find((c) => c.url.pathname === "/rest/v1/rpc/app_is_admin")!;
  assertEquals(rpc.headers.get("authorization"), "Bearer caller-jwt", "checked as the caller, not the service role");
  assertEquals(rpc.headers.get("apikey"), "anon-key-for-tests");
});

Deno.test("admin: every page of notification history, decoded, with a valid Apple token", async () => {
  let page = 0;
  route(admin(true), {
    method: "POST", path: "api.storekit.itunes.apple.com/inApps/v1/notificationHistory",
    respond: () => page++ === 0
      ? json({ hasMore: true, paginationToken: "P2", notificationHistory: [{ sendAttempts: [], signedPayload: jws({ notificationType: "DID_RENEW", data: { signedTransactionInfo: jws({ productId: "com.volee.individual" }) } }) }] })
      : json({ hasMore: false, notificationHistory: [{ sendAttempts: [], signedPayload: jws({ notificationType: "EXPIRED", data: {} }) }] }),
  });
  const r = await handler(post({ action: "notifications", since_days: 7 }, auth));
  const out = await r.json();
  assertEquals(r.status, 200);
  assertEquals(out.count, 2);
  assertEquals(out.notifications.map((n: { notificationType: string }) => n.notificationType), ["DID_RENEW", "EXPIRED"]);
  assertEquals(out.notifications[0].transaction.productId, "com.volee.individual");
  assertEquals(apple()[1].url.searchParams.get("paginationToken"), "P2");
  const window = JSON.parse(apple()[0].body);
  assert(Math.abs(window.endDate - window.startDate - 7 * 86400000) < 1000);

  const [h, c, s] = apple()[0].headers.get("authorization")!.replace(/^Bearer /, "").split(".");
  assertEquals(JSON.parse(new TextDecoder().decode(b64url(h))), { alg: "ES256", kid: "IAPKEY1234", typ: "JWT" });
  const claims = JSON.parse(new TextDecoder().decode(b64url(c)));
  assertEquals([claims.iss, claims.aud, claims.bid], ["issuer-uuid", "appstoreconnect-v1", "com.test.volee"]);
  assert(claims.exp - claims.iat <= 3600, "Apple refuses tokens longer than an hour");
  assert(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, keys.publicKey, b64url(s), new TextEncoder().encode(`${h}.${c}`)));
});

Deno.test("admin: a subscription's transaction history follows revisions", async () => {
  let page = 0;
  route(admin(true), {
    method: "GET", path: /^api\.storekit\.itunes\.apple\.com\/inApps\/v2\/history\/1000\b/,
    respond: () => page++ === 0
      ? json({ hasMore: true, revision: "R2", signedTransactions: [jws({ transactionId: "a" })] })
      : json({ hasMore: false, signedTransactions: [jws({ transactionId: "b" })] }),
  });
  const out = await (await handler(post({ action: "transactions", original_transaction_id: "1000" }, auth))).json();
  assertEquals(out.transactions.map((t: { transactionId: string }) => t.transactionId), ["a", "b"]);
  assertEquals(apple()[1].url.searchParams.get("revision"), "R2");
});

Deno.test("Apple errors come back as 502; unknown action as 400", async () => {
  route(admin(true), { path: /^api\.storekit\.itunes\.apple\.com/, respond: () => json({ errorCode: 4010000 }, 401) });
  assertEquals((await handler(post({ action: "transactions", original_transaction_id: "1" }, auth))).status, 502);
  assertEquals((await handler(post({ action: "nope" }, auth))).status, 400);
  assertEquals((await handler(new Request("https://fn.test/"))).status, 405);
});
