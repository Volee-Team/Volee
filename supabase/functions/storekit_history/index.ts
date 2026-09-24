// storekit_history — admin-only pull of Apple's own records, for reconciling
// revenue when our webhook missed events (it returned 401 until 2026-06-20).
//
// POST { action: "notifications", since_days?: number }   -> every notification
//        Apple sent in the window (Apple keeps 180 days), decoded.
// POST { action: "transactions", original_transaction_id } -> full history of
//        one subscription, decoded.
//
// Auth: caller must be in app_admins. Apple auth: an App Store Connect
// IN-APP PURCHASE key — APPLE_IAP_ISSUER_ID, APPLE_IAP_KEY_ID, APPLE_IAP_P8_KEY.
// Falls back to APPLE_KEY_ID / APPLE_P8_KEY (the push key) if the IAP ones
// are unset, which Apple will refuse if that key isn't IAP-enabled.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const BUNDLE_ID = Deno.env.get("APPLE_BUNDLE_ID") ?? "com.John-Dsouza.volee";
const ISSUER = Deno.env.get("APPLE_IAP_ISSUER_ID") ?? "";
const KEY_ID = Deno.env.get("APPLE_IAP_KEY_ID") ?? Deno.env.get("APPLE_KEY_ID") ?? "";
const P8 = Deno.env.get("APPLE_IAP_P8_KEY") ?? Deno.env.get("APPLE_P8_KEY") ?? "";

function json(b: unknown, s = 200) { return new Response(JSON.stringify(b), { status: s, headers: { "content-type": "application/json" } }); }
function decode(jws?: string) {
  if (!jws) return null;
  try { const p = jws.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"); return JSON.parse(atob(p + "=".repeat((4 - p.length % 4) % 4))); }
  catch { return null; }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  const auth = req.headers.get("Authorization") ?? "";
  const caller = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: auth } } });
  const { data: isAdmin } = await caller.rpc("app_is_admin");
  if (isAdmin !== true) return json({ error: "Admins only." }, 403);
  if (!ISSUER || !KEY_ID || !P8) return json({ error: "Apple API key not configured (APPLE_IAP_ISSUER_ID / APPLE_IAP_KEY_ID / APPLE_IAP_P8_KEY)." }, 500);

  const body = await req.json().catch(() => ({}));
  // The npm client's JWT signer trips Deno's crypto ("requires curve
  // prime256v1"), so sign the App Store Server API token ourselves — same
  // WebCrypto path send-push uses for APNs — and call the REST endpoints.
  const jwt = await appleJwt();
  const base = "https://api.storekit.itunes.apple.com";
  const call = async (path: string) => {
    const r = await fetch(base + path, { headers: { authorization: `Bearer ${jwt}` } });
    const text = await r.text();
    if (!r.ok) throw new Error(`Apple ${r.status}: ${text.slice(0, 300)}`);
    return JSON.parse(text);
  };
  const post = async (path: string, payload: unknown) => {
    const r = await fetch(base + path, { method: "POST", headers: { authorization: `Bearer ${jwt}`, "content-type": "application/json" }, body: JSON.stringify(payload) });
    const text = await r.text();
    if (!r.ok) throw new Error(`Apple ${r.status} on ${path}: ${text.slice(0, 300)} hdr=${JSON.stringify(Object.fromEntries(r.headers))}`);
    return JSON.parse(text);
  };

  try {
    if (body.action === "notifications") {
      const days = Number(body.since_days ?? 180);
      const end = Date.now(), start = end - days * 86400000;
      const out: unknown[] = []; let token: string | undefined;
      do {
        const page = await post("/inApps/v1/notificationHistory" + (token ? `?paginationToken=${token}` : ""), { startDate: start, endDate: end, transactionId: body.transaction_id ?? undefined });
        for (const item of page.notificationHistory ?? []) {
          const n = decode(item.signedPayload);
          out.push({ sendAttempts: item.sendAttempts, notificationType: n?.notificationType, subtype: n?.subtype, signedDate: n?.signedDate,
            transaction: decode(n?.data?.signedTransactionInfo), renewal: decode(n?.data?.signedRenewalInfo), environment: n?.data?.environment });
        }
        token = page.hasMore ? page.paginationToken : undefined;
      } while (token);
      return json({ count: out.length, notifications: out });
    }
    if (body.action === "transactions") {
      const out: unknown[] = []; let rev: string | undefined;
      do {
        const page = await call(`/inApps/v2/history/${body.original_transaction_id}?sort=ASCENDING` + (rev ? `&revision=${rev}` : ""));
        for (const s of page.signedTransactions ?? []) out.push(decode(s));
        rev = page.hasMore ? page.revision : undefined;
      } while (rev);
      return json({ count: out.length, transactions: out });
    }
    if (body.action === "test") {
      const r = await post("/inApps/v1/notifications/test", {});
      return json(r);
    }
    if (body.action === "test_status") {
      return json(await call(`/inApps/v1/notifications/test/${body.token}`));
    }
    return json({ error: "Unknown action" }, 400);
  } catch (e) {
    return json({ error: String((e as Error)?.message ?? e) }, 502);
  }
});

async function appleJwt(): Promise<string> {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: "ES256", kid: KEY_ID, typ: "JWT" };
  const payload = { iss: ISSUER, iat: now, exp: now + 1200, aud: "appstoreconnect-v1", bid: BUNDLE_ID };
  const input = `${enc(header)}.${enc(payload)}`;
  const pem = P8.replace(/-----BEGIN PRIVATE KEY-----/, "").replace(/-----END PRIVATE KEY-----/, "").replace(/\s+/g, "");
  const keyData = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", keyData, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(input)));
  const b64 = btoa(String.fromCharCode(...sig)).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
  return `${input}.${b64}`;
}
