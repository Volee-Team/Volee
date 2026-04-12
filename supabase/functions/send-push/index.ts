/**
 * Volee — send-push Edge Function
 *
 * Sends APNs push notifications to one or more users.
 * Called from Supabase Database Webhooks (Triggers) or from the iOS client.
 *
 * SETUP (one-time):
 *   1. In App Store Connect → Keys → Create a key with Apple Push Notifications
 *      service (APNs) enabled. Download the .p8 file.
 *   2. In Supabase Dashboard → Edge Functions → Secrets, add:
 *        APNS_KEY_ID      → the 10-char key ID from App Store Connect
 *        APNS_TEAM_ID     → your 10-char Apple Developer Team ID
 *        APNS_BUNDLE_ID   → com.yourname.volee   (your bundle identifier)
 *        APNS_PRIVATE_KEY → the full contents of the .p8 file (including header/footer)
 *   3. Deploy: supabase functions deploy send-push
 *   4. Create Database Webhooks in Supabase for the tables / events listed below.
 *
 * REQUEST BODY (JSON):
 *   {
 *     "recipientUserId": "uuid",         // target user
 *     "title": "New Challenge!",
 *     "body":  "John challenged you",
 *     "data":  { "type": "challenge", "challengeId": "uuid" }  // optional deep-link
 *   }
 *
 * DATABASE WEBHOOK EVENTS to wire up in Supabase Dashboard → Database → Webhooks:
 *   Table: challenges    Event: INSERT          → new challenge sent to a user
 *   Table: challenges    Event: UPDATE (status) → accepted / counter_offered / score_pending
 *   Table: friendships   Event: INSERT          → friend request sent
 *   Table: friendships   Event: UPDATE (status) → friend request accepted
 */

import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// ─── APNs JWT Helper ──────────────────────────────────────────────────────────

/** Build a short-lived APNs Bearer JWT (valid 60 minutes). */
async function buildApnsJwt(keyId: string, teamId: string, privateKeyPem: string): Promise<string> {
  const header  = { alg: "ES256", kid: keyId };
  const payload = { iss: teamId, iat: Math.floor(Date.now() / 1000) };

  const encode = (obj: object) =>
    btoa(JSON.stringify(obj)).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");

  const signingInput = `${encode(header)}.${encode(payload)}`;

  // Import the .p8 key (PKCS8 EC key)
  const pemBody = privateKeyPem
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\s+/g, "");
  const keyData = Uint8Array.from(atob(pemBody), c => c.charCodeAt(0));

  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    keyData,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );

  const sigBytes = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    cryptoKey,
    new TextEncoder().encode(signingInput)
  );

  const sig = btoa(String.fromCharCode(...new Uint8Array(sigBytes)))
    .replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");

  return `${signingInput}.${sig}`;
}

// ─── Send one APNs push ───────────────────────────────────────────────────────

async function sendApnsPush(
  token: string,
  title: string,
  body: string,
  data: Record<string, unknown>,
  badge: number | undefined,
  jwt: string,
  bundleId: string
) {
  const payload: Record<string, unknown> = {
    aps: {
      alert: { title, body },
      sound: "default",
      ...(badge !== undefined ? { badge } : {}),
    },
    ...data,
  };

  // APNs production endpoint — use api.sandbox.push.apple.com for development
  const url = `https://api.push.apple.com/3/device/${token}`;

  const resp = await fetch(url, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-topic": bundleId,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });

  if (!resp.ok) {
    const text = await resp.text();
    console.error(`[APNs] ${resp.status} for token ${token.slice(0, 8)}…: ${text}`);
  }
  return resp.ok;
}

// ─── Main handler ─────────────────────────────────────────────────────────────

serve(async (req) => {
  // Only accept POST
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const KEY_ID      = Deno.env.get("APNS_KEY_ID")      ?? "";
  const TEAM_ID     = Deno.env.get("APNS_TEAM_ID")     ?? "";
  const BUNDLE_ID   = Deno.env.get("APNS_BUNDLE_ID")   ?? "";
  const PRIVATE_KEY = Deno.env.get("APNS_PRIVATE_KEY") ?? "";

  if (!KEY_ID || !TEAM_ID || !BUNDLE_ID || !PRIVATE_KEY) {
    return new Response("Missing APNs environment variables", { status: 500 });
  }

  const { recipientUserId, title, body, data = {}, badge } = await req.json();
  if (!recipientUserId || !title || !body) {
    return new Response("Missing required fields", { status: 400 });
  }

  // Fetch all push tokens for the recipient from Supabase
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!
  );

  const { data: tokens, error } = await supabase
    .from("push_tokens")
    .select("token")
    .eq("user_id", recipientUserId)
    .eq("platform", "ios");

  if (error) {
    console.error("DB error fetching tokens:", error);
    return new Response("DB error", { status: 500 });
  }

  if (!tokens || tokens.length === 0) {
    return new Response(JSON.stringify({ sent: 0, reason: "no_tokens" }), {
      headers: { "content-type": "application/json" },
    });
  }

  // Build JWT once (valid for all sends in this request)
  const jwt = await buildApnsJwt(KEY_ID, TEAM_ID, PRIVATE_KEY);

  let sent = 0;
  for (const { token } of tokens) {
    const ok = await sendApnsPush(token, title, body, data, badge, jwt, BUNDLE_ID);
    if (ok) sent++;
  }

  return new Response(JSON.stringify({ sent, total: tokens.length }), {
    headers: { "content-type": "application/json" },
  });
});
