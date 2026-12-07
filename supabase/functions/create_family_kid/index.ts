// create_family_kid
//
// Provisions a new kid auth.users row + profile + family_members entry from
// the parent's session. Requires admin privileges (parents can't normally
// auth.admin.createUser), so this runs server-side with the service role.
//
// Authorization: the caller's JWT must belong to the OWNER of the
// requested family_id. Anyone else is rejected.
//
// 2026-05-04: date_of_birth made optional - kid runs their own onboarding
//             on first tile-tap to capture DOB + (if not preset) tier.
// 2026-05-05: ball_type added. When set ("Orange" | "Green" | "Yellow")
//             the kid's tier + starting rating are set immediately so
//             they skip the deferred placement step (Tara: "set up all
//             the kids info at onboarding, not later"). When omitted
//             (parent doesn't know yet), placement stays deferred - tier
//             null, rating 100, kid picks during their own onboarding.
//
// Apply via the MCP `deploy_edge_function` tool, or Supabase Dashboard.
//
// See CLAUDE.md → Family Plan & Subscriptions for the full design.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

function randomPassword(length = 32): string {
  // Crypto-strong random alphanumeric. The user never sees this - it lives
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
  date_of_birth?: string; // 'yyyy-MM-dd' - optional as of 2026-05-04
  city?: string;          // inherited from parent so the kid's onboarding pre-fills
  gender?: string;        // 'Boys' | 'Girls'
  parent_name?: string;   // parent's display_name; pre-fills the kid's "managed by" field
  ball_type?: string;     // 'Orange' | 'Green' | 'Yellow' - if set, picks the starting tier
}

// Ball-type → starting placement. Anchored mid-bucket so the kid sits
// comfortably in the tier rather than at a boundary the first match could
// flip. If the parent leaves ball_type unset we defer placement entirely
// (tier null) and the kid picks during their own onboarding on first
// tile-tap.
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
  // date_of_birth is no longer required - kid sets it during their own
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

  // Username uniqueness - citext UNIQUE on profiles.username gives the DB
  // truth, but we precheck for a clean error message. eq on citext already
  // ignores case; ilike made "_" a wildcard (Ace_Jr matched AceXJr).
  const { data: existing } = await adminClient
    .from("profiles")
    .select("id")
    .eq("username", username)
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

  // Insert profile row. If ball_type is set, place the kid directly into a
  // tier; otherwise leave tier null so the iOS `needsKidOnboarding` check
  // (tier == nil && ntrp == nil) fires on first tile-tap.
  //
  // city + parent_name are inherited from the parent (the iOS caller
  // fetches the parent profile and passes them through). Pre-filling
  // these here means the kid's ProfileSetupView shows them already
  // populated instead of demanding the kid re-type their parent's name
  // and city.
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
