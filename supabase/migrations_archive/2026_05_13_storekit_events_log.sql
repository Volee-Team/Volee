-- 2026-05-13 - StoreKit 2 server notifications log + tracking columns
-- on family_groups. See supabase/functions/storekit_notifications/index.ts
-- for the webhook that writes these rows.
--
-- Tables:
--   public.storekit_events - audit log of every notification Apple sends
--     (idempotent via notification_uuid UNIQUE). Service-role only.
--
-- New family_groups columns:
--   expires_at         - when the current subscription period ends
--   last_renewal_at    - last successful DID_RENEW timestamp
--   storekit_product_id - product_id from Apple (mirrors family.storeKitProductID)
--   storekit_original_transaction_id - the Apple original_transaction_id

CREATE TABLE IF NOT EXISTS public.storekit_events (
    id                          BIGSERIAL PRIMARY KEY,
    notification_uuid           TEXT UNIQUE,
    notification_type           TEXT,
    subtype                     TEXT,
    bundle_id                   TEXT,
    environment                 TEXT,
    original_transaction_id     TEXT,
    transaction_id              TEXT,
    web_order_line_item_id      TEXT,
    app_account_token           UUID,
    product_id                  TEXT,
    expires_date                TIMESTAMPTZ,
    purchase_date               TIMESTAMPTZ,
    revocation_date             TIMESTAMPTZ,
    raw_payload                 JSONB,
    processed_at                TIMESTAMPTZ,
    received_at                 TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS storekit_events_app_account_token_idx
    ON public.storekit_events(app_account_token);
CREATE INDEX IF NOT EXISTS storekit_events_original_tx_idx
    ON public.storekit_events(original_transaction_id);

ALTER TABLE public.storekit_events ENABLE ROW LEVEL SECURITY;

COMMENT ON TABLE public.storekit_events IS
  'Audit log of App Store Server Notifications V2 received by the storekit_notifications edge function. Service-role only.';

ALTER TABLE public.family_groups
    ADD COLUMN IF NOT EXISTS expires_at         TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS last_renewal_at    TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS storekit_product_id TEXT,
    ADD COLUMN IF NOT EXISTS storekit_original_transaction_id TEXT;

COMMENT ON COLUMN public.family_groups.expires_at IS
  'Set by the storekit_notifications webhook on SUBSCRIBED/DID_RENEW. UI can use this to show "renews on X" copy.';
COMMENT ON COLUMN public.family_groups.last_renewal_at IS
  'Updated on every DID_RENEW. Useful for billing-failure detection.';
COMMENT ON COLUMN public.family_groups.storekit_original_transaction_id IS
  'Apple original_transaction_id - the cross-renewal identifier. Joined back to storekit_events for full subscription history.';
