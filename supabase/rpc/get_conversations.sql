-- get_conversations(p_user_id)
-- Returns one row per conversation partner: latest message, partner profile info, unread count.
-- Used by the Social tab to render the conversation list.

CREATE OR REPLACE FUNCTION public.get_conversations(p_user_id uuid)
RETURNS TABLE(
    partner_id         uuid,
    partner_name       text,
    partner_avatar_url text,
    last_message       text,
    last_message_at    timestamptz,
    unread_count       bigint
)
LANGUAGE sql STABLE AS $function$
  WITH conversation_partners AS (
    SELECT DISTINCT
      CASE WHEN from_user = p_user_id THEN to_user ELSE from_user END AS partner
    FROM messages
    WHERE from_user = p_user_id OR to_user = p_user_id
  ),
  latest_messages AS (
    SELECT DISTINCT ON (cp.partner)
      cp.partner,
      m.body,
      m.created_at
    FROM conversation_partners cp
    JOIN messages m ON (
      (m.from_user = p_user_id AND m.to_user = cp.partner)
      OR (m.from_user = cp.partner AND m.to_user = p_user_id)
    )
    ORDER BY cp.partner, m.created_at DESC
  ),
  unread_counts AS (
    SELECT from_user AS partner, COUNT(*) AS cnt
    FROM messages
    WHERE to_user = p_user_id AND read_at IS NULL
    GROUP BY from_user
  )
  SELECT
    lm.partner AS partner_id,
    p.display_name AS partner_name,
    p.avatar_url AS partner_avatar_url,
    lm.body AS last_message,
    lm.created_at AS last_message_at,
    COALESCE(uc.cnt, 0) AS unread_count
  FROM latest_messages lm
  JOIN profiles p ON p.id = lm.partner
  LEFT JOIN unread_counts uc ON uc.partner = lm.partner
  ORDER BY lm.created_at DESC;
$function$;
