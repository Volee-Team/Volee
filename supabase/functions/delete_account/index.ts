// delete_account
//
// Permanently deletes the caller's Volee account. Required by Apple App
// Store Review Guideline 5.1.1(v): apps that let users create accounts
// must also let them delete those accounts (no email-support workaround).
//
// Behavior:
//
//   1. Verify the caller's JWT and resolve their user_id.
//
//   2. If the caller owns a family_groups row, cascade-delete the family:
//      - For every OTHER family_members row in that family (i.e. parents
//        and kids the owner provisioned), delete that user's auth.users
//        row. CASCADE on profile FK + family_members FK takes care of
//        the rest of their data.
//      - Drop the family_groups row itself (CASCADE drops the owner's
//        family_members row).
//
//   3. Delete the caller's auth.users row. CASCADE handles profile,
//      player_locations, challenges, matches, friendships, blocks,
//      reports, messages, conversation_participants, family_members
//      (in case they were a member but not owner), etc., assuming the
//      schema has ON DELETE CASCADE on user_id FKs (current schema
//      does for all tables created by the documented migrations).
//
//   4. Return 200 with a short JSON summary. The iOS client signs out
//      after receiving 200 and shows the auth screen.
//
// SECURITY:
//   - Service-role client is used for the destructive writes. The JWT
//     check above ensures only the caller can delete THEIR OWN account
//     (the user_id is read from the verified token, never from the
//     request body).
//   - No "delete user X" RPC is exposed; this function only ever
//     deletes the caller's own row.
//
// Apply via the MCP `deploy_edge_function` tool, or Supabase Dashboard.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return json({ error: "Missing Authorization" }, 401);
  }

  // 1. Verify caller.
  const callerClient = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: callerData, error: callerErr } = await callerClient.auth.getUser();
  if (callerErr || !callerData.user) {
    return json({ error: "Invalid session" }, 401);
  }
  const userId = callerData.user.id;

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let purgedDependents: string[] = [];

  // 2. If caller is a family owner, delete every dependent member's
  //    auth.users row before deleting the family_groups row.
  const { data: ownedFamily } = await admin
    .from("family_groups")
    .select("id, owner_id")
    .eq("owner_id", userId)
    .maybeSingle();

  if (ownedFamily) {
    const { data: members } = await admin
      .from("family_members")
      .select("user_id, role")
      .eq("family_id", ownedFamily.id);

    if (members) {
      for (const m of members) {
        if (m.user_id === userId) continue; // skip caller, handled in step 3
        // Only delete kid logins this family provisioned (synthetic
        // @kid.volee.local email). Never delete a real person's account just
        // because a family row names them (2026-11-18 audit finding).
        if (m.role !== "kid") continue;
        const { data: dep } = await admin.auth.admin.getUserById(m.user_id);
        if (!dep?.user?.email?.toLowerCase().endsWith("@kid.volee.local")) continue;
        const { error: delErr } = await admin.auth.admin.deleteUser(m.user_id);
        if (!delErr) {
          purgedDependents.push(m.user_id);
        }
        // If deletion fails for a dependent we still continue — better
        // to orphan one row than to half-delete the caller.
      }
    }

    // family_groups row goes via the FK CASCADE when the owner's auth.users
    // row is deleted in step 3, but we delete it explicitly here so the
    // remaining family_members rows (now-orphaned dependents that may have
    // failed to delete above) don't strand. CASCADE on family_members FK to
    // family_groups handles those.
    await admin.from("family_groups").delete().eq("id", ownedFamily.id);
  }

  // 3. Delete the caller. CASCADE on profile + every FK referencing
  //    auth.users(id) takes care of all of their data.
  const { error: selfErr } = await admin.auth.admin.deleteUser(userId);
  if (selfErr) {
    return json({ error: `Could not delete account: ${selfErr.message}` }, 500);
  }

  return json({
    deleted: userId,
    purged_dependents: purgedDependents,
  });
});

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}
