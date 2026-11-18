/**
 * Volee - send-push Edge Function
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

/** Constant-time string compare so the secret can't be guessed via timing. */
function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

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
    ...Object.fromEntries(Object.entries(data ?? {}).filter(([k]) => k !== "aps")),
  };

  // APNs production endpoint - use api.sandbox.push.apple.com for development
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

  // ─── Authorization (added 2026-06-19 security fix) ──────────────────────────
  // This endpoint used to be unauthenticated: anyone with the URL could push
  // arbitrary notifications (spam / phishing deep links) to any user by uuid.
  // A caller must now be EITHER:
  //   (a) a trusted server / DB webhook presenting the shared secret in the
  //       `x-push-secret` header (set PUSH_SHARED_SECRET in function secrets,
  //       and add that header to each Database Webhook), OR
  //   (b) a signed-in user — the iOS client attaches its access token
  //       automatically via supabase.functions.invoke(), and getUser() rejects
  //       the anon key (which has no associated user).
  let callerId: string | null = null;
  {
    const expectedSecret = Deno.env.get("PUSH_SHARED_SECRET") ?? "";
    const providedSecret = req.headers.get("x-push-secret") ?? "";
    const authHeader     = req.headers.get("Authorization") ?? "";

    let authorized = false;

    if (expectedSecret && providedSecret && timingSafeEqual(providedSecret, expectedSecret)) {
      authorized = true; // trusted server / DB webhook
    } else if (authHeader.toLowerCase().startsWith("bearer ")) {
      const token = authHeader.slice(7).trim();
      try {
        const authClient = createClient(
          Deno.env.get("SUPABASE_URL")!,
          Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
        );
        const { data: { user } } = await authClient.auth.getUser(token);
        if (user) { authorized = true; callerId = user.id; } // a real signed-in user
      } catch (_e) {
        // fall through to 401
      }
    }

    if (!authorized) {
      return new Response("Unauthorized", { status: 401 });
    }
  }

  const KEY_ID      = Deno.env.get("APPLE_KEY_ID")   ?? "";
  const TEAM_ID     = Deno.env.get("APPLE_TEAM_ID")  ?? "";
  const BUNDLE_ID   = Deno.env.get("APPLE_BUNDLE_ID") ?? "";
  const PRIVATE_KEY = Deno.env.get("APPLE_P8_KEY")   ?? "";

  if (!KEY_ID || !TEAM_ID || !BUNDLE_ID || !PRIVATE_KEY) {
    return new Response("Missing APNs environment variables", { status: 500 });
  }

  const parsed = await req.json();
  const { recipientUserId, title, body } = parsed;
  let { data = {}, badge } = parsed;
  if (!recipientUserId || !title || !body) {
    return new Response("Missing required fields", { status: 400 });
  }

  // Fetch all push tokens for the recipient from Supabase
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!
  );

  // Audit 2026-11-18: a signed-in user (not the trusted shared-secret caller)
  // may only send the app's own match-score notices, to the other player of a
  // challenge they share. No custom data/badge, short body. Server callers
  // (DB triggers, webhooks) use the shared secret and are unchanged.
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(recipientUserId))) {
    return new Response("Bad recipient", { status: 400 });
  }
  if (callerId) {
    const ALLOWED_TITLES = new Set(["Score to Confirm", "Score Confirmed!", "Score Disputed"]);
    if (!ALLOWED_TITLES.has(String(title)) || String(body).length > 200 || recipientUserId === callerId) {
      return new Response("Forbidden", { status: 403 });
    }
    const { data: shared, error: relErr } = await supabase
      .from("challenges")
      .select("id")
      .or(`and(from_user.eq.${callerId},to_user.eq.${recipientUserId}),and(from_user.eq.${recipientUserId},to_user.eq.${callerId})`)
      .in("status", ["accepted", "scheduled", "score_pending", "completed"])
      .limit(1);
    if (relErr || !shared || shared.length === 0) {
      return new Response("Forbidden", { status: 403 });
    }
    data = {};
    badge = undefined;
  }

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
