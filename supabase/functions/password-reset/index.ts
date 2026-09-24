// password-reset
//
// Username-based password reset without exposing emails (2026-09-24).
// Companion to `sign-in`; same reason (the pre-login email lookup RPC was
// public). Only used when the user typed a USERNAME. When they typed an
// email the client keeps calling Supabase Auth directly, unchanged.
//
// POST { action: "request", username }
//   -> 200 { ok: true } always (never reveals whether the username exists).
//      If it does, Supabase Auth sends the usual recovery email, whose
//      template carries the 6-digit {{ .Token }}.
//
// POST { action: "complete", username, code, newPassword }
//   -> 200 { ok: true } after: verify the recovery OTP, set the new
//      password, sign out every session (same end state as the old
//      client flow: user lands on AuthView and signs in fresh).
//   -> 400 { error } one generic message for bad code / unknown user.
//
// Deployed with verify_jwt = false: callers are signed out.

import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const AUTH = `${Deno.env.get("SUPABASE_URL")}/auth/v1`;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const BAD_CODE = "That code didn't work or has expired. Request a new one.";

async function emailFor(username: string): Promise<string | null> {
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data, error } = await admin.rpc("get_email_for_username", { p_username: username });
  if (error) throw new Error(error.message);
  return data ?? null;
}

serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  let body: { action?: string; username?: string; code?: string; newPassword?: string };
  try { body = await req.json(); } catch { return Response.json({ error: "Bad request" }, { status: 400 }); }
  const username = (body.username ?? "").trim();
  if (!username || username.length > 64 || username.includes("@")) {
    return Response.json({ error: "Enter your username." }, { status: 400 });
  }

  let email: string | null;
  try { email = await emailFor(username); } catch (e) {
    console.error("[password-reset] lookup failed:", (e as Error).message);
    return Response.json({ error: "Couldn't reach the server. Try again." }, { status: 500 });
  }

  if (body.action === "request") {
    if (email) {
      const r = await fetch(`${AUTH}/recover`, {
        method: "POST",
        headers: { apikey: ANON, "content-type": "application/json" },
        body: JSON.stringify({ email }),
      });
      if (r.status === 429) return Response.json({ error: "Too many reset emails. Wait a few minutes." }, { status: 429 });
      if (!r.ok) console.error("[password-reset] recover", r.status, await r.text());
    }
    return Response.json({ ok: true });
  }

  if (body.action === "complete") {
    const code = (body.code ?? "").trim();
    const newPassword = body.newPassword ?? "";
    if (code.length < 6) return Response.json({ error: "Enter the 6-digit code from your email." }, { status: 400 });
    if (newPassword.length < 8) return Response.json({ error: "Password must be at least 8 characters." }, { status: 400 });
    if (!email) return Response.json({ error: BAD_CODE }, { status: 400 });

    const v = await fetch(`${AUTH}/verify`, {
      method: "POST",
      headers: { apikey: ANON, "content-type": "application/json" },
      body: JSON.stringify({ type: "recovery", email, token: code }),
    });
    if (v.status === 429) return Response.json({ error: "Too many tries. Wait a few minutes." }, { status: 429 });
    if (!v.ok) return Response.json({ error: BAD_CODE }, { status: 400 });
    const session = await v.json();
    const bearer = { apikey: ANON, authorization: `Bearer ${session.access_token}`, "content-type": "application/json" };

    const u = await fetch(`${AUTH}/user`, { method: "PUT", headers: bearer, body: JSON.stringify({ password: newPassword }) });
    if (!u.ok) {
      const t = await u.text();
      console.error("[password-reset] update", u.status, t);
      const weak = t.toLowerCase().includes("password");
      return Response.json({ error: weak ? "Pick a stronger password." : "Couldn't update the password. Try again." }, { status: 400 });
    }
    await fetch(`${AUTH}/logout?scope=global`, { method: "POST", headers: bearer });
    return Response.json({ ok: true });
  }

  return Response.json({ error: "Unknown action" }, { status: 400 });
});
