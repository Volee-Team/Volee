// storekit_notifications against a fake Apple chain. Rules
// (supabase/functions/storekit_notifications/index.ts, CLAUDE.md
// Subscriptions/Webhook):
// - Only a notification signed through a trusted root, with Apple's App Store
//   marker certificates, for our bundle (and app id in Production), is
//   believed. Anything else is 401 and changes no subscription.
// - A verified event sets family_groups.subscription_status for the owner in
//   appAccountToken: renewals active, expiry/refund/revoke expired.
// - A notification already processed changes nothing the second time.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { calls, loadFunction, post, route, rows, type Route, test } from "./harness.ts";
import { makeChain, signJws, type Chain } from "./fake_apple.ts";

const trusted = await makeChain();
const stranger = await makeChain();                       // valid chain, root we don't trust
const noLeafMarker = await makeChain({ leafMarker: false }); // e.g. an Apple Pay cert under a real root
const noWwdrMarker = await makeChain({ interMarker: false });
const expired = await makeChain({ expiredLeaf: true });
// The real attack: Apple's root is public, so an attacker can put it in x5c[2]
// with their own intermediate and leaf (carrying the marker OIDs).
const underOurRoot: Chain = { ...stranger, x5c: [stranger.x5c[0], stranger.x5c[1], trusted.x5c[2]] };
// Our real intermediate, but a leaf it never signed.
const foreignLeaf: Chain = { ...stranger, x5c: [stranger.x5c[0], trusted.x5c[1], trusted.x5c[2]] };
const b64 = (u: Uint8Array) => btoa(String.fromCharCode(...u));

const handler = await loadFunction("storekit_notifications", {
  APPLE_BUNDLE_ID: "com.test.volee",
  APPLE_APP_APPLE_ID: "123456789",
  APPLE_ROOT_CA_B64: [trusted, noLeafMarker, noWwdrMarker, expired].map((c) => b64(c.rootDer)).join(","),
});

const OWNER = "11111111-1111-4111-8111-111111111111";
type Opts = { type?: string; subtype?: string; env?: string; bundle?: string; txBundle?: string; product?: string; appAppleId?: number; uuid?: string; token?: string | null; expires?: number };
async function notification(o: Opts = {}, chain: Chain = trusted, txChain: Chain = chain) {
  const { type = "DID_RENEW", subtype, env = "Production", bundle = "com.test.volee", txBundle = bundle,
    product = "com.volee.family3", appAppleId = 123456789, uuid = crypto.randomUUID(), token = OWNER,
    expires = Date.now() + 30 * 86400000 } = o;
  const tx = await signJws({
    originalTransactionId: "1000", transactionId: "1001", productId: product, bundleId: txBundle,
    purchaseDate: Date.UTC(2026, 11, 1), originalPurchaseDate: Date.UTC(2026, 10, 1), expiresDate: expires,
    environment: env, type: "Auto-Renewable Subscription", ...(token ? { appAccountToken: token } : {}),
  }, txChain);
  return signJws({ notificationType: type, subtype, notificationUUID: uuid, version: "2.0", signedDate: Date.now(),
    data: { bundleId: bundle, environment: env, appAppleId, signedTransactionInfo: tx } }, chain);
}

function world(processed = false): Route[] {
  return [
    { method: "GET", path: "/rest/v1/storekit_events", respond: rows(processed ? [{ id: 1, processed_at: "2026-12-01T00:00:00Z" }] : []) },
    { method: "POST", path: "/rest/v1/storekit_events", respond: () => new Response(null, { status: 201 }) },
    { method: "PATCH", path: "/rest/v1/storekit_events", respond: () => new Response(null, { status: 204 }) },
    { method: "PATCH", path: "/rest/v1/family_groups", respond: () => new Response(null, { status: 204 }) },
    { method: "POST", path: "/rest/v1/app_settings", respond: () => new Response(null, { status: 201 }) },
  ];
}
const statusWrites = () => calls.filter((c) => c.method === "PATCH" && c.url.pathname === "/rest/v1/family_groups");
const anyEventWrite = () => calls.some((c) => c.url.pathname === "/rest/v1/storekit_events" && c.method !== "GET");

test("a verified renewal marks the owner's family active", async () => {
  route(...world());
  const r = await handler(post({ signedPayload: await notification() }));
  assertEquals(r.status, 200);
  const [w] = statusWrites();
  assertEquals(w.url.searchParams.get("owner_id"), `eq.${OWNER}`);
  const body = JSON.parse(w.body);
  assertEquals([body.subscription_status, body.storekit_product_id], ["active", "com.volee.family3"]);
  assert(Date.parse(body.expires_at) > Date.now(), "expires_at comes from the transaction");
  assert(calls.some((c) => c.method === "PATCH" && c.url.pathname === "/rest/v1/storekit_events"), "marked processed");
});

test("forged or wrong notifications: 401, no subscription change, no event row", async () => {
  const base = await notification({ type: "DID_RENEW" });
  const [h, , s] = base.split(".");
  const tampered = `${h}.${(await notification({ token: "22222222-2222-4222-8222-222222222222" })).split(".")[1]}.${s}`;
  const cases: [string, string][] = [
    ["signed under a root we don't trust", await notification({}, stranger)],
    ["leaf without the App Store marker", await notification({}, noLeafMarker)],
    ["intermediate without the WWDR marker", await notification({}, noWwdrMarker)],
    ["attacker's intermediate presented under our root", await notification({}, underOurRoot)],
    ["leaf our intermediate never signed", await notification({}, foreignLeaf)],
    ["leaf certificate expired", await notification({}, expired)],
    ["payload swapped after signing", tampered],
    ["another app's bundle", await notification({ bundle: "com.other.app", txBundle: "com.test.volee" })],
    ["transaction for another bundle", await notification({ txBundle: "com.other.app" })],
    ["transaction signed by a stranger", await notification({}, trusted, stranger)],
    ["Production for another app id", await notification({ appAppleId: 999 })],
    ["unknown environment", await notification({ env: "Xcode" })],
    ["not a JWS", "abc.def"],
  ];
  for (const [name, signedPayload] of cases) {
    route(...world());
    assertEquals((await handler(post({ signedPayload }))).status, 401, name);
    assertEquals(statusWrites().length, 0, name);
    assert(!anyEventWrite(), name);
  }
});

test("Sandbox doesn't need the app id", async () => {
  route(...world());
  assertEquals((await handler(post({ signedPayload: await notification({ env: "Sandbox", appAppleId: 0 }) }))).status, 200);
  assertEquals(statusWrites().length, 1);
});

test("each event type sets the status Apple's meaning calls for", async () => {
  const expect: [string, string | undefined, string | null][] = [
    ["SUBSCRIBED", "INITIAL_BUY", "active"], ["DID_RENEW", undefined, "active"], ["OFFER_REDEEMED", undefined, "active"],
    ["DID_FAIL_TO_RENEW", "GRACE_PERIOD", "active"], ["DID_FAIL_TO_RENEW", undefined, "expired"],
    ["EXPIRED", "VOLUNTARY", "expired"], ["GRACE_PERIOD_EXPIRED", undefined, "expired"],
    ["REFUND", undefined, "expired"], ["REVOKE", undefined, "expired"],
    // Apple declined the customer's refund request: the subscription stands.
    ["REFUND_DECLINED", undefined, null],
    ["TEST", undefined, null], ["PRICE_INCREASE", "ACCEPTED", null], ["RENEWAL_EXTENDED", undefined, null],
    // Turning auto-renew off or on changes nothing now: they keep what they
    // paid for until it expires, and EXPIRED ends it. It must never re-open
    // an expired family (it arrives during billing retry too).
    ["DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", null], ["DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", null],
    // Apple reversed a refund: the subscription is paid for again.
    ["REFUND_REVERSED", undefined, "active"],
  ];
  for (const [type, subtype, status] of expect) {
    route(...world());
    assertEquals((await handler(post({ signedPayload: await notification({ type, subtype }) }))).status, 200, type);
    const got = statusWrites().map((w) => JSON.parse(w.body).subscription_status)[0] ?? null;
    assertEquals(got, status, `${type}${subtype ? "/" + subtype : ""}`);
  }
});

test("a reversed refund doesn't re-open a subscription that has since expired", async () => {
  route(...world());
  const r = await handler(post({ signedPayload: await notification({ type: "REFUND_REVERSED", expires: Date.now() - 86400000 }) }));
  assertEquals(r.status, 200);
  assertEquals(statusWrites().length, 0);
});

test("no status change without a known product or an account token", async () => {
  for (const o of [{ product: "com.volee.student" }, { token: null }] as Opts[]) {
    route(...world());
    assertEquals((await handler(post({ signedPayload: await notification(o) }))).status, 200);
    assertEquals(statusWrites().length, 0, JSON.stringify(o));
  }
});

test("Apple retrying a processed notification changes nothing", async () => {
  route(...world(true));
  const r = await handler(post({ signedPayload: await notification({ type: "EXPIRED" }) }));
  assertEquals((await r.json()).duplicate, true);
  assertEquals(statusWrites().length, 0);
  assert(!anyEventWrite());
});

test("bad requests", async () => {
  route(...world());
  assertEquals((await handler(post({}))).status, 400);
  assertEquals((await handler(post("not json"))).status, 400);
  assertEquals((await handler(new Request("https://fn.test/"))).status, 405);
  assertEquals(calls.length, 0);
});
