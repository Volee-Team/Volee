// create_family_kid
//
// Provisions a new kid auth.users row + profile + family_members entry from
// the parent's session. Requires admin privileges (parents can't normally
// auth.admin.createUser), so this runs server-side with the service role.
//
// Authorization: the caller's JWT must belong to the OWNER of the
// requested family_id. Anyone else is rejected.
//
// 2026-05-04 update: date_of_birth is now optional. The kid runs their own
// onboarding the first time their tile is tapped in the family picker (per
// CLAUDE.md "Family Plan & Subscriptions"), and that flow collects DOB +
// places them on a tier. We seed `tier: null` here so the iOS
// `needsKidOnboarding` detection (`tier == nil && ntrp == nil`) actually
// fires — a placeholder tier=1 was silently routing kids straight to
// MainView with no onboarding.
//
// Apply via Supabase Dashboard → Edge Functions → create_family_kid →
// Deploy new version (MCP runs read-only).
//
// See CLAUDE.md → Family Plan & Subscriptions for the full design.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

function randomPassword(length = 32): string {
  // Crypto-strong random alphanumeric. The user never sees this — it lives
  // in family_members.session_secret and the picker uses it transparently.
  const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
  const buf = new Uint8Array(length);
  crypto.getRandomValues(buf);
  let out = "";
  for (let i = 0; i < length; i++) {
    out += chars[buf[i] % chars.length];
  }
  return out;
}

function syntheticEmail(username: string): string {
  // Match Volee/Models/Family.swift FamilyKidEmail.email(forUsername:).
  return `${username.toLowerCase()}@kid.volee.local`;
}

interface CreateKidPayload {
  family_id: string;
  username: string;
  display_name: string;
  date_of_birth?: string; // 'yyyy-MM-dd' — optional as of 2026-05-04
  city?: string;          // inherited from parent so the kid's onboarding pre-fills
  gender?: string;        // 'Boys' | 'Girls'
  parent_name?: string;   // parent's display_name; inherited so kid's onboarding pre-fills the "managed by" field
  ball_type?: string;     // 'Orange' | 'Green' | 'Yellow' — added 2026-05-05.
                          //   Drives initial tier so kids skip the deferred
                          //   first-tap onboarding. Orange→T1, Green→T3, Yellow→T5.
}

/**
 * Map a ball type to the starting (tier, rating) pair. Tara 2026-05-05:
 * "set up all the kids info at onboarding, not later." Each ball maps to
 * the Recreational variant of its color band, mid-tier rating.
 *   Orange → T1, rating 150 (mid of 100–199)
 *   Green  → T3, rating 350 (mid of 300–399)
 *   Yellow → T5, rating 550 (mid of 500–599)
 * If ball is missing, return (null, 100) so iOS's `needsKidOnboarding`
 * still fires for legacy callers.
 */
function placementFor(ballType: string | undefined): { tier: number | null; rating: number } {
  switch (ballType) {
    case "Orange": return { tier: 1, rating: 150 };
    case "Green":  return { tier: 3, rating: 350 };
    case "Yellow": return { tier: 5, rating: 550 };
    default:       return { tier: null, rating: 100 };
  }
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return new Response(JSON.stringify({ error: "Missing Authorization" }), {
      status: 401,
      headers: { "content-type": "application/json" },
    });
  }

  let payload: CreateKidPayload;
  try {
    payload = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON body" }), {
      status: 400,
      headers: { "content-type": "application/json" },
    });
  }

  // Basic validation. We re-validate on the server because client checks
  // can be bypassed (someone could call this edge function directly).
  // date_of_birth is no longer required — kid sets it during their own
  // onboarding the first time their tile is tapped.
  const { family_id, username, display_name, date_of_birth } = payload;
  if (!family_id || !username || !display_name) {
    return new Response(JSON.stringify({ error: "family_id, username, display_name required" }), {
      status: 400,
      headers: { "content-type": "application/json" },
    });
  }

  if (username.length < 3 || !/^[a-zA-Z0-9_]+$/.test(username)) {
    return new Response(JSON.stringify({ error: "Username must be 3+ chars, alphanumeric/underscore only" }), {
      status: 400,
      headers: { "content-type": "application/json" },
    });
  }

  // Verify caller. Use the anon client with the caller's JWT to look up
  // their user_id (RLS enforced).
  const callerClient = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: callerData, error: callerError } = await callerClient.auth.getUser();
  if (callerError || !callerData.user) {
    return new Response(JSON.stringify({ error: "Invalid session" }), {
      status: 401,
      headers: { "content-type": "application/json" },
    });
  }
  const callerId = callerData.user.id;

  // Verify caller owns the requested family. We use the service-role client
  // for this read to avoid an RLS roundtrip.
  const adminClient = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: family, error: familyErr } = await adminClient
    .from("family_groups")
    .select("id, owner_id, plan_tier")
    .eq("id", family_id)
    .maybeSingle();

  if (familyErr || !family) {
    return new Response(JSON.stringify({ error: "Family not found" }), {
      status: 404,
      headers: { "content-type": "application/json" },
    });
  }
  if (family.owner_id !== callerId) {
    return new Response(JSON.stringify({ error: "Only the family owner can add kids" }), {
      status: 403,
      headers: { "content-type": "application/json" },
    });
  }

  if (family.plan_tier !== "family" && family.plan_tier !== "family_plus_one") {
    return new Response(JSON.stringify({ error: "Solo plans cannot add kids. Upgrade to a family plan first." }), {
      status: 400,
      headers: { "content-type": "application/json" },
    });
  }

  // Username uniqueness — citext UNIQUE on profiles.username gives the DB
  // truth, but we precheck for a clean error message.
  const { data: existing } = await adminClient
    .from("profiles")
    .select("id")
    .ilike("username", username)
    .maybeSingle();
  if (existing) {
    return new Response(JSON.stringify({ error: "Username already taken" }), {
      status: 409,
      headers: { "content-type": "application/json" },
    });
  }

  // Create the auth user.
  const email = syntheticEmail(username);
  const password = randomPassword();

  const { data: created, error: createErr } = await adminClient.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { display_name, role: "kid" },
  });

  if (createErr || !created.user) {
    return new Response(JSON.stringify({ error: createErr?.message ?? "Could not create kid auth user" }), {
      status: 500,
      headers: { "content-type": "application/json" },
    });
  }
  const newUserId = created.user.id;

  // Insert profile row. As of 2026-05-05, parents enter the kid's full
  // info at signup (name, DOB, gender, ball type) so we can place them
  // on a tier immediately. No more deferred first-tap onboarding. Falling
  // back to tier=null + rating=100 when ball_type is missing keeps the
  // legacy "first-tap onboarding" path alive for any caller still using
  // the old shape.
  const placement = placementFor(payload.ball_type);
  const { error: profileErr } = await adminClient
    .from("profiles")
    .insert({
      id: newUserId,
      display_name,
      username,
      sport: "tennis",
      rating: placement.rating,
      tier: placement.tier,
      city: payload.city ?? null,
      gender: payload.gender ?? null,
      date_of_birth: date_of_birth ?? null,
      parent_name: payload.parent_name ?? null,
      ball_type: payload.ball_type ?? null,
    });

  if (profileErr) {
    // Roll back the auth user so we don't strand it.
    await adminClient.auth.admin.deleteUser(newUserId);
    return new Response(JSON.stringify({ error: profileErr.message }), {
      status: 500,
      headers: { "content-type": "application/json" },
    });
  }

  // Insert family_members row with the session_secret. The composition
  // trigger will reject this if the cap is exceeded.
  const { data: memberRow, error: memberErr } = await adminClient
    .from("family_members")
    .insert({
      family_id,
      user_id: newUserId,
      role: "kid",
      session_secret: password,
    })
    .select()
    .single();

  if (memberErr) {
    // Roll back profile + auth user.
    await adminClient.from("profiles").delete().eq("id", newUserId);
    await adminClient.auth.admin.deleteUser(newUserId);
    return new Response(JSON.stringify({ error: memberErr.message }), {
      status: 500,
      headers: { "content-type": "application/json" },
    });
  }

  return new Response(
    JSON.stringify({
      user_id: newUserId,
      member_id: memberRow.id,
      username,
      synthetic_email: email,
    }),
    { status: 200, headers: { "content-type": "application/json" } }
  );
});
