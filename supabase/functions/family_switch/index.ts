// family_switch
//
// Mints a passwordless one-time sign-in token (Supabase magic-link OTP)
// for a target family member so the iOS picker can hop between accounts
// inside the family WITHOUT ever needing the target's password.
//
// Why this exists: the previous design required us to grab the parent's
// plaintext password during signIn() and stash it in iOS Keychain +
// `family_groups.owner_secret`. That broke for every parent whose
// session was restored from disk (we never saw the plaintext to grab).
// Magic-link OTPs sidestep the entire problem - service-role mints a
// token, the client exchanges it for a fresh session via verifyOTP.
//
// Authorization:
//   - Caller must be signed in.
//   - Caller and target MUST share a family_groups row.
//
// Returns: { email, token, target_user_id }
//   - email: target's auth email (synthetic for kids, real for parents)
//   - token: the `hashed_token` from generateLink - pass to
//            supabase.auth.verifyOTP(tokenHash:, type: .magiclink)
//   - target_user_id: convenience for the client (lets it skip a
//                     getSession() round-trip after sign-in)
//
// Apply via mcp__supabase__deploy_edge_function (or Supabase Dashboard
// → Edge Functions → family_switch → Deploy new version).

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

interface SwitchPayload {
  target_member_id: string; // family_members.id
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return jsonError("Missing Authorization", 401);
  }

  let payload: SwitchPayload;
  try {
    payload = await req.json();
  } catch {
    return jsonError("Invalid JSON body", 400);
  }

  if (!payload.target_member_id) {
    return jsonError("target_member_id required", 400);
  }

  // Identify caller via their JWT (anon client + caller's auth header).
  const callerClient = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: callerData, error: callerError } = await callerClient.auth.getUser();
  if (callerError || !callerData.user) {
    return jsonError("Invalid session", 401);
  }
  const callerId = callerData.user.id;

  // Service-role client for admin operations (bypasses RLS - we enforce
  // family-membership manually below).
  const adminClient = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Look up the target family_members row.
  const { data: targetMember, error: targetErr } = await adminClient
    .from("family_members")
    .select("id, family_id, user_id, role")
    .eq("id", payload.target_member_id)
    .maybeSingle();
  if (targetErr || !targetMember) {
    return jsonError("Target member not found", 404);
  }

  // Same-family check. Service-role bypasses RLS so we have to enforce
  // this explicitly - without it, anyone could mint a token for any user.
  const { data: callerMember, error: callerMemberErr } = await adminClient
    .from("family_members")
    .select("id")
    .eq("user_id", callerId)
    .eq("family_id", targetMember.family_id)
    .maybeSingle();
  if (callerMemberErr || !callerMember) {
    return jsonError("Caller is not a member of the target's family", 403);
  }

  // Resolve the target's email.
  const { data: targetUser, error: tuErr } = await adminClient.auth.admin.getUserById(targetMember.user_id);
  if (tuErr || !targetUser?.user?.email) {
    return jsonError("Target user not found", 404);
  }
  const targetEmail = targetUser.user.email;

  // Generate the magic-link token. The link is NOT emailed - generateLink
  // returns the token in the response body so we can hand it to the client
  // for an in-app verifyOTP call.
  const { data: linkData, error: linkErr } = await adminClient.auth.admin.generateLink({
    type: "magiclink",
    email: targetEmail,
  });
  if (linkErr) {
    return jsonError(`Could not generate token: ${linkErr.message}`, 500);
  }
  const token = linkData?.properties?.hashed_token;
  if (!token) {
    return jsonError("No token in generateLink response", 500);
  }

  return new Response(
    JSON.stringify({
      email: targetEmail,
      token,
      target_user_id: targetMember.user_id,
    }),
    { status: 200, headers: { "content-type": "application/json" } }
  );
});

function jsonError(message: string, status: number): Response {
  // Log every failure so the Supabase Functions log shows the WHY when
  // a 4xx/5xx surfaces in the iOS client. Without this we'd see the
  // status code in the device console but have no way to diagnose
  // server-side what tripped (auth, family check, generateLink, etc).
  console.error(`[family_switch] ${status}: ${message}`);
  return new Response(
    JSON.stringify({ error: message }),
    { status, headers: { "content-type": "application/json" } }
  );
}
