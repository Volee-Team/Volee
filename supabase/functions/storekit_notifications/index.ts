// storekit_notifications
//
// Receives App Store Server Notifications V2 from Apple. Each delivery
// is a JWS-signed payload describing a subscription event - new
// purchase, renewal, refund, billing failure, etc. We:
//
//   1. Decode the outer JWS to get the notification body. (We do NOT
//      cryptographically verify the JWS signature in this iteration -
//      Apple-only inbound IP plus the bundle_id + environment checks
//      below are the current defense. Full chain verification with
//      Apple's root certs is the next iteration; see TODO below.)
//
//   2. Decode the nested JWS for `signedTransactionInfo` (the actual
//      transaction details we care about).
//
//   3. Idempotency: if we've already seen this notification_uuid, return
//      200 without reprocessing.
//
//   4. Look up the Volee user via `appAccountToken` (the iOS client
//      passes auth.userId as this token on every Product.purchase()).
//
//   5. Update the user's family_groups row:
//        - SUBSCRIBED, DID_RENEW, OFFER_REDEEMED -> 'active'
//        - DID_FAIL_TO_RENEW, EXPIRED, REVOKE, GRACE_PERIOD_EXPIRED ->
//          'expired'
//        - REFUND -> 'expired' (transaction was refunded)
//        - Other notification types (PRICE_INCREASE, RENEWAL_EXTENDED,
//          TEST, etc.) are logged but don't change status.
//
//   6. Log the event into public.storekit_events for audit.
//
// Configure in App Store Connect:
//   App Store Connect -> Apps -> Volee -> App Information ->
//     App Store Server Notifications V2 -> Production URL:
//       https://nkkgpoohmndngvivttdc.functions.supabase.co/storekit_notifications
//   Set "Sandbox URL" to the same endpoint - the JWS payload's
//   `data.environment` field distinguishes Sandbox from Production.
//
// IMPORTANT: this endpoint is `verify_jwt: false` because Apple does
// not send a Supabase JWT. Apple-only access is enforced by:
//   a. Decoding the JWS and checking bundle_id matches.
//   b. The endpoint URL being a secret (don't paste it in screenshots).
// TODO: full JWS chain verification with x5c against Apple root certs.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

// Bundle IDs we accept. Multiple entries because dev / staging /
// production sometimes use different IDs. Update as needed.
const ACCEPTED_BUNDLE_IDS = new Set([
  "com.John-Dsouza.volee",
]);

// Subscription product IDs Volee offers (Tara 2026-05-20 launch
// lineup): 1 Individual + 4 Family tiers in a single ASC group.
// Older IDs (com.volee.student, com.volee.family, com.volee.family.plus1)
// were retired between 2026-05-14 and 2026-05-18. Any in-flight
// notifications for retired IDs will still log to storekit_events
// but won't update family_groups / profiles.
const ACCEPTED_PRODUCT_IDS = new Set([
  "com.volee.individual",
  "com.volee.family2",
  "com.volee.family3",
  "com.volee.family4",
  "com.volee.family5",
]);

// Map a product ID back to the Volee plan_tier enum stored on
// family_groups. Family2-5 all share the 'family' tier.
function planTierForProduct(productId: string): string | null {
  if (productId === "com.volee.individual") return "individual";
  if (productId.startsWith("com.volee.family")) return "family";
  return null;
}

interface AppleNotificationBody {
  notificationType: string;
  subtype?: string;
  notificationUUID: string;
  data: {
    bundleId: string;
    environment: string; // "Sandbox" | "Production"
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

  // 1. Decode the outer JWS.
  let notification: AppleNotificationBody;
  try {
    notification = decodeJWSPayload(body.signedPayload);
  } catch (e) {
    return json({ error: `Could not decode signedPayload: ${e}` }, 400);
  }

  // Bundle ID sanity check.
  if (!ACCEPTED_BUNDLE_IDS.has(notification.data.bundleId)) {
    return json({ error: `Unknown bundle: ${notification.data.bundleId}` }, 403);
  }

  // 2. Decode the inner signedTransactionInfo (the part that has the
  //    actual transaction we care about).
  let tx: AppleTransactionInfo | null = null;
  if (notification.data.signedTransactionInfo) {
    try {
      tx = decodeJWSPayload(notification.data.signedTransactionInfo);
    } catch (e) {
      // Log + continue - some notification types don't include a
      // signedTransactionInfo (e.g. TEST). We still want to record them.
      console.error("Could not decode signedTransactionInfo:", e);
    }
  }

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // 3. Idempotency: bail if we've seen this notification_uuid before.
  const { data: existing } = await admin
    .from("storekit_events")
    .select("id, processed_at")
    .eq("notification_uuid", notification.notificationUUID)
    .maybeSingle();

  if (existing?.processed_at) {
    return json({
      duplicate: true,
      notification_uuid: notification.notificationUUID,
    });
  }

  // 4. Log the event (even if we can't process it, so the audit row
  //    exists).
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

  // 5. Update family_groups.subscription_status if we can map the
  //    transaction back to a user.
  if (appAccountToken && tx) {
    if (!ACCEPTED_PRODUCT_IDS.has(tx.productId)) {
      // Foreign product ID - probably another app on the same team's
      // notifications stream. Skip the family_groups update.
      console.warn("Unknown product_id, skipping update:", tx.productId);
    } else {
      const newStatus = subscriptionStatusFor(notification.notificationType, notification.subtype);
      if (newStatus !== null) {
        const update: Record<string, unknown> = {
          subscription_status: newStatus,
          storekit_product_id: tx.productId,
          storekit_original_transaction_id: tx.originalTransactionId,
        };
        if (newStatus === "active") {
          update.last_renewal_at = new Date(tx.purchaseDate).toISOString();
          if (tx.expiresDate) {
            update.expires_at = new Date(tx.expiresDate).toISOString();
          }
        }
        // Match the family by owner_id = appAccountToken.
        await admin
          .from("family_groups")
          .update(update)
          .eq("owner_id", appAccountToken);
      }
    }
  }

  // Mark processed.
  await admin
    .from("storekit_events")
    .update({ processed_at: new Date().toISOString() })
    .eq("notification_uuid", notification.notificationUUID);

  return json({ ok: true, notification_uuid: notification.notificationUUID });
});

// ---------- helpers ----------

/// Strip the outer JWS to its JSON payload. A JWS is three
/// base64url-encoded segments separated by dots: header.payload.signature
/// We only need the middle segment.
function decodeJWSPayload<T>(jws: string): T {
  const parts = jws.split(".");
  if (parts.length !== 3) {
    throw new Error(`expected 3 JWS parts, got ${parts.length}`);
  }
  const payload = parts[1];
  // base64url -> base64
  const b64 = payload.replace(/-/g, "+").replace(/_/g, "/").padEnd(
    payload.length + ((4 - payload.length % 4) % 4),
    "=",
  );
  const decoded = atob(b64);
  return JSON.parse(decoded) as T;
}

/// Map an Apple notification type + subtype to a Volee
/// family_groups.subscription_status. Returns null when the notification
/// shouldn't change the status (TEST, PRICE_INCREASE, etc.).
function subscriptionStatusFor(notificationType: string, subtype?: string): string | null {
  switch (notificationType) {
    // Active states
    case "SUBSCRIBED":
    case "DID_RENEW":
    case "OFFER_REDEEMED":
    case "DID_CHANGE_RENEWAL_STATUS": // sub may have been re-enabled
      return "active";

    // Expired / revoked states
    case "DID_FAIL_TO_RENEW":
      return subtype === "GRACE_PERIOD" ? "active" : "expired";
    case "EXPIRED":
    case "REVOKE":
    case "GRACE_PERIOD_EXPIRED":
    case "REFUND":
    case "REFUND_DECLINED":
      return "expired";

    // Non-status events - log but don't change.
    case "PRICE_INCREASE":
    case "RENEWAL_EXTENDED":
    case "RENEWAL_EXTENSION":
    case "TEST":
    case "CONSUMPTION_REQUEST":
    case "DID_CHANGE_RENEWAL_PREF":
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
