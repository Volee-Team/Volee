// sign-in
//
// Username + password sign-in without exposing emails (2026-09-24).
//
// Before this, the iOS client called the `get_email_for_username` RPC
// pre-login to turn a username into an email. That RPC was executable by
// the anon role, so anyone could pull any user's email by guessing
// usernames. Now the lookup happens here with the service role and the
// client only ever receives session tokens.
//
// POST { username, password }  ->  200 { access_token, refresh_token }
//                                  400 { error } for unknown user AND wrong
//                                      password (same body: no enumeration)
//                                  429 { error } when Auth rate-limits
//
// Email sign-in (input contains '@') never comes here; the client signs in
// directly, unchanged.
//
// RATE LIMIT NOTE: the password check is Supabase Auth's token endpoint,
// called from this function's egress IP, so every username sign-in shares
// one per-IP allowance (default 30 / 5 min). If username sign-ins ever hit
// 429 in practice, raise "Sign-ins and sign-ups" in Dashboard > Auth >
// Rate Limits.
//
// Deployed with verify_jwt = false (see supabase/config.toml): callers are
// signed out by definition.

import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const GENERIC = "Username or password is incorrect.";
const fail = () => Response.json({ error: GENERIC }, { status: 400 });

serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  let body: { username?: string; password?: string };
  try { body = await req.json(); } catch { return fail(); }
  const username = (body.username ?? "").trim();
  const password = body.password ?? "";
  if (!username || !password || username.length > 64 || username.includes("@")) return fail();

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: email, error } = await admin.rpc("get_email_for_username", { p_username: username });
  if (error) {
    console.error("[sign-in] lookup failed:", error.message);
    return Response.json({ error: "Couldn't sign in right now. Try again." }, { status: 500 });
  }
  if (!email) return fail();

  const r = await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { apikey: Deno.env.get("SUPABASE_ANON_KEY")!, "content-type": "application/json" },
    body: JSON.stringify({ email, password }),
  });
  if (r.status === 429) return Response.json({ error: "Too many sign-in attempts. Wait a few minutes." }, { status: 429 });
  if (!r.ok) return fail();

  const s = await r.json();
  return Response.json({ access_token: s.access_token, refresh_token: s.refresh_token });
});
