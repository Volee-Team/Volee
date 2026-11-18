// family_transfer — hand a family member their own account (defect 03b).
//
// POST { action: "start",  member_id: <family_members.id>, email: "<real email>" }
// POST { action: "cancel", transfer_id: <family_transfers.id> }
//
// Only the family OWNER may call either. "start" swaps the member's login
// email from the synthetic <username>@kid.volee.local to their real address,
// records a pending transfer, and sends a password-reset email there. The
// member sets a password, signs in, and accepts in the app
// (family_transfer_accept). "cancel" puts the old login email back.
//
// Changing another user's auth email needs the service role, which is why
// this is an edge function and not an RPC.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}
function fail(message: string, status: number): Response {
  console.error(`[family_transfer] ${status}: ${message}`);
  return json({ error: message }, status);
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return fail("Missing Authorization", 401);

  let body: { action?: string; member_id?: string; email?: string; transfer_id?: string; send_email?: boolean };
  try { body = await req.json(); } catch { return fail("Invalid JSON body", 400); }

  const callerClient = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: authHeader } } });
  const { data: callerData, error: callerError } = await callerClient.auth.getUser();
  if (callerError || !callerData.user) return fail("Invalid session", 401);
  const callerId = callerData.user.id;

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

  if (body.action === "start") {
    const email = (body.email ?? "").trim().toLowerCase();
    if (!body.member_id || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return fail("Enter a valid email address.", 400);
    if (email.endsWith("@kid.volee.local")) return fail("Enter their real email address.", 400);

    const { data: member } = await admin.from("family_members")
      .select("id, family_id, user_id, role").eq("id", body.member_id).maybeSingle();
    if (!member || member.role !== "kid") return fail("That family member wasn't found.", 404);

    const { data: family } = await admin.from("family_groups").select("id, owner_id").eq("id", member.family_id).maybeSingle();
    if (!family || family.owner_id !== callerId) return fail("Only the family manager can do this.", 403);

    const { data: okAge } = await admin.rpc("family_member_transferable", { p_kid: member.user_id });
    if (okAge !== true) return fail("This is available from 30 days before their 18th birthday.", 400);

    const { data: existing } = await admin.from("family_transfers")
      .select("id").eq("kid_id", member.user_id).eq("status", "pending").maybeSingle();
    if (existing) return fail("A transfer is already waiting for them to accept.", 409);

    const { data: taken } = await admin.rpc("auth_email_taken", { p_email: email });
    if (taken === true) return fail("That email already has a Volee account.", 409);

    const { data: target, error: tErr } = await admin.auth.admin.getUserById(member.user_id);
    if (tErr || !target?.user?.email) return fail("Their login wasn't found.", 404);
    const oldEmail = target.user.email;
    // Only kid logins this family provisioned (synthetic @kid.volee.local)
    // can be re-emailed. Defense in depth for the 2026-11-18 audit finding:
    // never rebind a real person's login just because a family row names them.
    if (!oldEmail.toLowerCase().endsWith("@kid.volee.local")) return fail("That family member wasn't found.", 404);

    const { error: upErr } = await admin.auth.admin.updateUserById(member.user_id, { email, email_confirm: true });
    if (upErr) {
      const taken = /already|registered|exists/i.test(upErr.message);
      return fail(taken ? "That email already has a Volee account." : `Couldn't update their login: ${upErr.message}`, taken ? 409 : 500);
    }

    const { data: row, error: insErr } = await admin.from("family_transfers").insert({
      family_id: member.family_id, kid_id: member.user_id, owner_id: callerId, new_email: email, old_email: oldEmail,
    }).select("id").single();
    if (insErr) {
      await admin.auth.admin.updateUserById(member.user_id, { email: oldEmail, email_confirm: true });
      return fail(`Couldn't record the transfer: ${insErr.message}`, 500);
    }

    // Password-reset email to the new address. Best effort: the member can
    // also tap "Forgot password?" themselves.
    // send_email:false is for automated probes against undeliverable
    // test addresses, so they don't bounce.
    if (body.send_email === false) return json({ transfer_id: row.id, email, reset_email_sent: false });
    const anon = createClient(SUPABASE_URL, ANON_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
    const { error: mailErr } = await anon.auth.resetPasswordForEmail(email);
    return json({ transfer_id: row.id, email, reset_email_sent: !mailErr });
  }

  if (body.action === "cancel") {
    if (!body.transfer_id) return fail("transfer_id required", 400);
    const { data: t } = await admin.from("family_transfers")
      .select("id, owner_id, kid_id, old_email, status").eq("id", body.transfer_id).maybeSingle();
    if (!t || t.status !== "pending") return fail("That transfer isn't pending.", 404);
    if (t.owner_id !== callerId) return fail("Only the family manager can do this.", 403);

    const { error: upErr } = await admin.auth.admin.updateUserById(t.kid_id, { email: t.old_email, email_confirm: true });
    if (upErr) return fail(`Couldn't restore their login: ${upErr.message}`, 500);
    await admin.from("family_transfers").update({ status: "cancelled", settled_at: new Date().toISOString() }).eq("id", t.id);
    return json({ cancelled: true });
  }

  return fail("Unknown action", 400);
});
