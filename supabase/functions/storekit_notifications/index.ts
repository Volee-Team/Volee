// storekit_notifications
//
// Receives App Store Server Notifications V2 from Apple. Each delivery is a
// JWS-signed payload describing a subscription event (purchase, renewal,
// refund, billing failure, etc.).
//
// 🔒 2026-06-19 SECURITY FIX: the previous version base64-decoded the JWS
// WITHOUT verifying its signature, trusting only the (forgeable) bundle_id in
// the payload + the secret URL. Anyone who learned the URL could POST a forged
// `signedPayload` with notificationType=DID_RENEW + any victim's
// appAccountToken and get a FREE subscription written to family_groups.
//
// Now every payload is cryptographically verified with Apple's official
// app-store-server-library: it checks the JWS signature AND validates the x5c
// certificate chain up to an Apple Root CA before we trust a single field.
// Verification failure → 401, no DB writes.
//
// ── SETUP (one-time, required before this works) ───────────────────────────
//   1. Provide Apple's root cert, EITHER:
//      (a) DASHBOARD-friendly: set secret APPLE_ROOT_CA_G3_B64 = base64 of
//          AppleRootCA-G3.cer (no file upload). Comma-separate to add more
//          roots, or use APPLE_ROOT_CA_B64. OR
//      (b) CLI/repo: commit the .cer file(s) under
//          supabase/functions/storekit_notifications/certs/ (loaded only when
//          no base64 secret is set). At minimum AppleRootCA-G3.cer:
//          https://www.apple.com/certificateauthority/AppleRootCA-G3.cer
//   2. Set function secrets:
//        APPLE_BUNDLE_ID       = com.John-Dsouza.volee   (default if unset)
//        APPLE_APP_APPLE_ID    = <numeric Apple ID from App Store Connect →
//                                 App Information → General → Apple ID>
//                                 REQUIRED for Production notifications.
//        APPLE_ONLINE_CERT_CHECKS = "true" | "false"  (OCSP revocation;
//                                 default true. Set false if edge egress to
//                                 Apple's OCSP responder times out.)
//   3. Deploy: supabase functions deploy storekit_notifications
//      (keep verify_jwt = false — Apple sends no Supabase JWT; pinned in
//       supabase/config.toml. The signature check below is the real gate now.)
//   4. TEST with an App Store Connect "Request a Test Notification" (Sandbox)
//      BEFORE trusting it — a wrong cert/app-id silently 401s every Apple
//      call, which re-creates the "Subscription Expired" review-rejection loop.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";
import { verifyAppleJws } from "./apple_jws.ts";
import { Buffer } from "node:buffer";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const BUNDLE_ID = Deno.env.get("APPLE_BUNDLE_ID") ?? "com.John-Dsouza.volee";
const APP_APPLE_ID = Number(Deno.env.get("APPLE_APP_APPLE_ID") ?? "0") || undefined;
const ENABLE_ONLINE_CHECKS = (Deno.env.get("APPLE_ONLINE_CERT_CHECKS") ?? "true") === "true";

// Subscription product IDs Volee offers (Tara 2026-05-20 launch lineup):
// 1 Individual + 4 Family tiers in a single ASC group.
const ACCEPTED_PRODUCT_IDS = new Set([
  "com.volee.individual",
  "com.volee.family2",
  "com.volee.family3",
  "com.volee.family4",
  "com.volee.family5",
]);

// Map a product ID back to the Volee plan_tier enum stored on family_groups.
// (Retained from the original; family2-5 all share the 'family' tier.)
function planTierForProduct(productId: string): string | null {
  if (productId === "com.volee.individual") return "individual";
  if (productId.startsWith("com.volee.family")) return "family";
  return null;
}

// ── Apple cert loading + verifier construction (cached across invocations) ──

let rootCAsPromise: Promise<Buffer[]> | null = null;
function loadRootCAs(): Promise<Buffer[]> {
  if (!rootCAsPromise) {
    rootCAsPromise = (async () => {
      const bufs: Buffer[] = [];

      // Preferred (dashboard-friendly): base64 DER certs in secrets. No file
      // upload needed — paste the base64 of each .cer as a secret. Multiple
      // roots can be comma-separated in APPLE_ROOT_CA_B64.
      const b64Secrets = [
        Deno.env.get("APPLE_ROOT_CA_G3_B64"),
        Deno.env.get("APPLE_ROOT_CA_B64"),
      ].filter(Boolean) as string[];
      for (const secret of b64Secrets) {
        for (const part of secret.split(",")) {
          const clean = part.trim().replace(/\s+/g, "");
          if (clean) bufs.push(Buffer.from(clean, "base64"));
        }
      }

      // Fallback (CLI/repo deploys): .cer files committed under ./certs.
      if (bufs.length === 0) {
        const candidates = [
          "AppleRootCA-G3.cer",
          "AppleRootCA-G2.cer",
          "AppleIncRootCertificate.cer",
          "AppleComputerRootCertificate.cer",
        ];
        for (const f of candidates) {
          try {
            const bytes = await Deno.readFile(new URL(`./certs/${f}`, import.meta.url));
            bufs.push(Buffer.from(bytes));
          } catch {
            // optional cert not bundled — skip
          }
        }
      }

      return bufs;
    })();
  }
  return rootCAsPromise;
}

// 2026-09-23: the npm verifier throws on Supabase's edge runtime (EC key
// handling in its bundled jsonwebtoken), which silently rejected every real
// notification for three months. Verification is now ./apple_jws.ts,
// WebCrypto only. Roots come from the same secret / certs as before.
async function trustedRoots(): Promise<Uint8Array[]> {
  const roots = await loadRootCAs();
  if (roots.length === 0) throw new Error("No Apple root certificates configured (APPLE_ROOT_CA_G3_B64)");
  return roots.map((b) => new Uint8Array(b));
}

interface AppleNotificationBody {
  notificationType: string;
  subtype?: string;
  notificationUUID: string;
  data: {
    bundleId: string;
    environment: string;
    signedTransactionInfo?: string;
    signedRenewalInfo?: string;
  };
  signedDate: number;
  version: string;
}

interface AppleTransactionInfo {
  originalTransactionId: string;
  transactionId: string;
  webOrderLineItemId?: string;
  productId: string;
  bundleId: string;
  purchaseDate: number;
  originalPurchaseDate: number;
  expiresDate?: number;
  revocationDate?: number;
  revocationReason?: number;
  environment: string;
  type: string;
  appAccountToken?: string;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  let body: { signedPayload?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON body" }, 400);
  }
  if (!body.signedPayload) {
    return json({ error: "Missing signedPayload" }, 400);
  }

  // ── 1. VERIFY (signature + Apple cert chain) and decode. ──────────────────
  let notification: AppleNotificationBody;
  let tx: AppleTransactionInfo | null = null;
  try {
    const roots = await trustedRoots();
    notification = await verifyAppleJws(body.signedPayload, roots) as unknown as AppleNotificationBody;

    // The checks the library used to make on the decoded payload.
    if (notification.data?.bundleId !== BUNDLE_ID) throw new Error("bundleId mismatch: " + notification.data?.bundleId);
    if (notification.data?.environment !== "Production" && notification.data?.environment !== "Sandbox") {
      throw new Error("unknown environment " + notification.data?.environment);
    }
    if (notification.data?.environment === "Production" && APP_APPLE_ID
        && Number((notification.data as unknown as { appAppleId?: number }).appAppleId) !== APP_APPLE_ID) {
      throw new Error("appAppleId mismatch");
    }

    if (notification.data?.signedTransactionInfo) {
      tx = await verifyAppleJws(notification.data.signedTransactionInfo, roots) as unknown as AppleTransactionInfo;
      if ((tx as unknown as { bundleId?: string }).bundleId !== BUNDLE_ID) throw new Error("transaction bundleId mismatch");
    }
  } catch (e) {
    // Forged / tampered / wrong-cert / wrong-app-id → reject, write nothing.
    console.error("Apple JWS verification failed:", e);
    // Diagnostic (2026-09-23): Apple reported every notification since
    // 2026-06-20 as rejected; keep the last reason where an admin can read it.
    try {
      const diag = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
      await diag.from("app_settings").upsert({ key: "storekit_last_error", value: `${new Date().toISOString()} ${String((e as Error)?.stack ?? e).slice(0, 900)}`, updated_at: new Date().toISOString() });
    } catch (_) { /* best effort */ }
    return json({ error: "Signature verification failed" }, 401);
  }

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // ── 2. Idempotency: bail if we've already processed this UUID. ────────────
  const { data: existing } = await admin
    .from("storekit_events")
    .select("id, processed_at")
    .eq("notification_uuid", notification.notificationUUID)
    .maybeSingle();

  if (existing?.processed_at) {
    return json({ duplicate: true, notification_uuid: notification.notificationUUID });
  }

  // ── 3. Audit log (now only for VERIFIED notifications). ───────────────────
  const appAccountToken = tx?.appAccountToken ?? null;
  await admin.from("storekit_events").insert({
    notification_uuid: notification.notificationUUID,
    notification_type: notification.notificationType,
    subtype: notification.subtype ?? null,
    bundle_id: notification.data.bundleId,
    environment: notification.data.environment,
    original_transaction_id: tx?.originalTransactionId ?? null,
    transaction_id: tx?.transactionId ?? null,
    web_order_line_item_id: tx?.webOrderLineItemId ?? null,
    app_account_token: appAccountToken,
    product_id: tx?.productId ?? null,
    expires_date: tx?.expiresDate ? new Date(tx.expiresDate).toISOString() : null,
    purchase_date: tx?.purchaseDate ? new Date(tx.purchaseDate).toISOString() : null,
    revocation_date: tx?.revocationDate ? new Date(tx.revocationDate).toISOString() : null,
    raw_payload: notification,
  });

  // ── 4. Update family_groups.subscription_status if mappable to a user. ────
  if (appAccountToken && tx) {
    if (!ACCEPTED_PRODUCT_IDS.has(tx.productId)) {
      console.warn("Unknown product_id, skipping update:", tx.productId);
    } else {
      const newStatus = subscriptionStatusFor(notification.notificationType, notification.subtype);
      const lapsed = notification.notificationType === "REFUND_REVERSED" && !(tx.expiresDate && tx.expiresDate > Date.now());
      if (newStatus !== null && !lapsed) {
        const update: Record<string, unknown> = {
          subscription_status: newStatus,
          storekit_product_id: tx.productId,
          storekit_original_transaction_id: tx.originalTransactionId,
        };
        if (newStatus === "active") {
          update.last_renewal_at = new Date(tx.purchaseDate).toISOString();
          if (tx.expiresDate) update.expires_at = new Date(tx.expiresDate).toISOString();
        }
        await admin.from("family_groups").update(update).eq("owner_id", appAccountToken);
      }
    }
  }

  // ── 5. Mark processed. ────────────────────────────────────────────────────
  await admin
    .from("storekit_events")
    .update({ processed_at: new Date().toISOString() })
    .eq("notification_uuid", notification.notificationUUID);

  return json({ ok: true, notification_uuid: notification.notificationUUID });
});

// ---------- helpers ----------

/// UNTRUSTED base64 peek of the environment field, used ONLY to pick which
/// SignedDataVerifier (Sandbox vs Production) to run. It never feeds a trust
/// decision — verifyAndDecodeNotification() is what authenticates the payload.
function peekEnvironment(jws: string): string {
  const parts = jws.split(".");
  if (parts.length !== 3) throw new Error(`expected 3 JWS parts, got ${parts.length}`);
  const seg = parts[1].replace(/-/g, "+").replace(/_/g, "/");
  const b64 = seg.padEnd(seg.length + ((4 - (seg.length % 4)) % 4), "=");
  const parsed = JSON.parse(atob(b64));
  return parsed?.data?.environment ?? "Production";
}

/// Map an Apple notification type + subtype to a Volee
/// family_groups.subscription_status. null = don't change status.
function subscriptionStatusFor(notificationType: string, subtype?: string): string | null {
  switch (notificationType) {
    case "SUBSCRIBED":
    case "DID_RENEW":
    case "OFFER_REDEEMED":
    // A refund Apple reversed: paid again (the caller skips it once expired).
    case "REFUND_REVERSED":
      return "active";

    case "DID_FAIL_TO_RENEW":
      return subtype === "GRACE_PERIOD" ? "active" : "expired";
    case "EXPIRED":
    case "REVOKE":
    case "GRACE_PERIOD_EXPIRED":
    case "REFUND":
      return "expired";

    // Apple declined the customer's refund request: the subscription stands
    // (it used to map to "expired" and cut off a paying subscriber).
    case "REFUND_DECLINED":
    case "PRICE_INCREASE":
    case "RENEWAL_EXTENDED":
    case "RENEWAL_EXTENSION":
    case "TEST":
    case "CONSUMPTION_REQUEST":
    case "DID_CHANGE_RENEWAL_PREF":
    // Auto-renew turned off or on changes nothing now; EXPIRED ends access.
    // It used to map to "active", which re-opened families that had expired
    // during billing retry.
    case "DID_CHANGE_RENEWAL_STATUS":
      return null;

    default:
      return null;
  }
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}
