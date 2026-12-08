// create_family_kid. Rules (supabase/functions/create_family_kid/index.ts,
// CLAUDE.md Family Plan): only the owner of a family plan adds kids; a kid
// gets a synthetic @kid.volee.local login with a random password that lives
// only in family_members.session_secret; a failure part way leaves nothing
// stranded.
import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { calls, json, loadFunction, post, route, rows, type Route, rowsWhere, test } from "./harness.ts";

const handler = await loadFunction("create_family_kid");
const OWNER = "11111111-1111-4111-8111-111111111111";
const STRANGER = "22222222-2222-4222-8222-222222222222";
const NEW_KID = "33333333-3333-4333-8333-333333333333";
const FAM = "99999999-9999-4999-8999-999999999999";
const auth = { Authorization: "Bearer caller" };

type World = { caller?: string; plan?: string; taken?: boolean; profileFails?: boolean; memberFails?: boolean };
function world(w: World = {}): Route[] {
  const { caller = OWNER, plan = "family", taken = false, profileFails = false, memberFails = false } = w;
  return [
    { method: "GET", path: "/auth/v1/user", respond: () => json({ id: caller, aud: "authenticated" }) },
    { method: "GET", path: "/rest/v1/family_groups", respond: rowsWhere({ id: `eq.${FAM}` }, [{ id: FAM, owner_id: OWNER, plan_tier: plan }]) },
    { method: "GET", path: "/rest/v1/profiles", // profiles.username is citext: an exact match already ignores case, and
    // "_" must not act as a wildcard (Ace_Jr is not AceXJr).
    respond: rowsWhere({ username: "eq.Ace_Jr" }, taken ? [{ id: "someone" }] : []) },
    { method: "POST", path: "/auth/v1/admin/users", respond: () => json({ id: NEW_KID, email: "x" }) },
    { method: "POST", path: "/rest/v1/profiles", respond: () => profileFails ? json({ message: "profile insert failed" }, 400) : new Response(null, { status: 201 }) },
    { method: "POST", path: "/rest/v1/family_members", respond: (req) => memberFails
      ? json({ message: "Family plans allow up to 5 playing members" }, 400)
      : rows([{ id: "member-1", family_id: FAM, user_id: NEW_KID, role: "kid" }])(req) },
    { method: "DELETE", path: "/rest/v1/profiles", respond: () => new Response(null, { status: 204 }) },
    { method: "GET", path: `/auth/v1/admin/users/${NEW_KID}`, respond: () => json({ id: NEW_KID }) },
    { method: "DELETE", path: `/auth/v1/admin/users/${NEW_KID}`, respond: () => json({}) },
  ];
}
const kid = (extra: Record<string, unknown> = {}) =>
  post({ family_id: FAM, username: "Ace_Jr", display_name: "Ace", ...extra }, auth);
const body = (method: string, path: string) => JSON.parse(calls.find((c) => c.method === method && c.url.pathname === path)!.body);
const created = () => calls.filter((c) => c.method === "POST" && c.url.pathname === "/auth/v1/admin/users");

test("the owner adds a kid with a synthetic login and a secret only the family row holds", async () => {
  route(...world());
  const r = await handler(kid({ ball_type: "Yellow", city: "Atlanta" }));
  const text = await r.text();
  assertEquals([r.status, JSON.parse(text)], [200, { user_id: NEW_KID, member_id: "member-1", username: "Ace_Jr", synthetic_email: "ace_jr@kid.volee.local" }]);
  const user = body("POST", "/auth/v1/admin/users");
  assertEquals([user.email, user.email_confirm], ["ace_jr@kid.volee.local", true]);
  assertMatch(user.password, /^[A-Za-z0-9]{32}$/);
  assertEquals(body("POST", "/rest/v1/family_members").session_secret, user.password);
  assertEquals(body("POST", "/rest/v1/family_members").role, "kid");
  assert(!text.includes(user.password), "the password never goes back to the client");
  const profile = body("POST", "/rest/v1/profiles");
  assertEquals([profile.id, profile.tier, profile.rating, profile.city], [NEW_KID, 5, 550, "Atlanta"]);
});

test("two kids never share a password", async () => {
  route(...world());
  await handler(kid());
  await handler(kid());
  const [a, b] = created().map((c) => JSON.parse(c.body).password);
  assert(a !== b);
});

test("ball type picks the starting tier; none defers placement", async () => {
  for (const [ball, tier, rating] of [["Orange", 1, 150], ["Green", 3, 350], ["Yellow", 5, 550], [undefined, null, 100]] as const) {
    route(...world());
    await handler(kid({ ball_type: ball }));
    const p = body("POST", "/rest/v1/profiles");
    assertEquals([p.tier, p.rating], [tier, rating], String(ball));
  }
});

test("refused before any login is created", async () => {
  const cases: [string, World, Record<string, unknown>, number][] = [
    ["not the owner", { caller: STRANGER }, {}, 403],
    ["a solo plan", { plan: "individual" }, {}, 400],
    ["username taken", { taken: true }, {}, 409],
    ["username too short", {}, { username: "ab" }, 400],
    ["username with symbols", {}, { username: "ace jr!" }, 400],
    ["no display name", {}, { display_name: "" }, 400],
  ];
  for (const [name, w, extra, status] of cases) {
    route(...world(w));
    assertEquals((await handler(kid(extra))).status, status, name);
    assertEquals(created().length, 0, name);
  }
  route(...world());
  assertEquals((await handler(post({ family_id: FAM, username: "ace", display_name: "A" }))).status, 401);
  assertEquals((await handler(post("not json", auth))).status, 400);
});

test("a full family (member insert refused) leaves no profile and no login behind", async () => {
  route(...world({ memberFails: true }));
  assertEquals((await handler(kid())).status, 500);
  assertEquals(calls.find((c) => c.method === "DELETE" && c.url.pathname === "/rest/v1/profiles")!.url.searchParams.get("id"), `eq.${NEW_KID}`);
  assert(calls.some((c) => c.method === "DELETE" && c.url.pathname === `/auth/v1/admin/users/${NEW_KID}`));
});

test("a failed profile insert removes the login", async () => {
  route(...world({ profileFails: true }));
  assertEquals((await handler(kid())).status, 500);
  assert(calls.some((c) => c.method === "DELETE" && c.url.pathname === `/auth/v1/admin/users/${NEW_KID}`));
  assert(!calls.some((c) => c.url.pathname === "/rest/v1/family_members"));
});
