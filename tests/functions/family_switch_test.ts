// family_switch. Rule (supabase/functions/family_switch/index.ts): it mints a
// sign-in token for a family member only when the caller is in the same
// family. The service role skips RLS, so this check is the only thing
// stopping anyone from taking over any account.
import { assertEquals } from "jsr:@std/assert@1";
import { calls, json, loadFunction, post, route, rows, type Route } from "./harness.ts";

const handler = await loadFunction("family_switch");
const ME = "11111111-1111-4111-8111-111111111111";
const KID = "33333333-3333-4333-8333-333333333333";
const FAM = "99999999-9999-4999-8999-999999999999";
const OTHER_FAM = "88888888-8888-4888-8888-888888888888";
const KID_MEMBER = "kid-member-row";

const caller = (id: string | null): Route => ({
  method: "GET", path: "/auth/v1/user",
  respond: () => id ? json({ id, aud: "authenticated" }) : json({ msg: "bad jwt" }, 401),
});
// family_members: the target row, and whether ME has a row in `myFamily`.
const members = (myFamily: string | null): Route => ({
  method: "GET", path: "/rest/v1/family_members",
  respond: (req) => {
    const q = new URL(req.url).searchParams;
    if (q.get("id") === `eq.${KID_MEMBER}`) return rows([{ id: KID_MEMBER, family_id: FAM, user_id: KID, role: "kid" }])(req);
    if (q.get("id")) return rows([])(req);
    const mine = q.get("user_id") === `eq.${ME}` && myFamily && q.get("family_id") === `eq.${myFamily}`;
    return rows(mine ? [{ id: "my-row" }] : [])(req);
  },
});
const admin: Route[] = [
  { method: "GET", path: `/auth/v1/admin/users/${KID}`, respond: () => json({ id: KID, email: "kid@kid.volee.local" }) },
  { method: "POST", path: "/auth/v1/admin/generate_link", respond: () => json({
    id: KID, email: "kid@kid.volee.local", action_link: "https://x", email_otp: "000000",
    hashed_token: "HASHED", redirect_to: "", verification_type: "magiclink" }) },
];
const minted = () => calls.filter((c) => c.url.pathname === "/auth/v1/admin/generate_link");
const auth = { Authorization: "Bearer me" };

Deno.test("same family: a magic-link token for the target", async () => {
  route(caller(ME), members(FAM), ...admin);
  const r = await handler(post({ target_member_id: KID_MEMBER }, auth));
  assertEquals([r.status, await r.json()], [200, { email: "kid@kid.volee.local", token: "HASHED", target_user_id: KID }]);
  assertEquals(JSON.parse(minted()[0].body).email, "kid@kid.volee.local");
  assertEquals(JSON.parse(minted()[0].body).type, "magiclink");
});

Deno.test("another family's member: refused, no token minted", async () => {
  for (const mine of [OTHER_FAM, null]) {
    route(caller(ME), members(mine), ...admin);
    assertEquals((await handler(post({ target_member_id: KID_MEMBER }, auth))).status, 403);
    assertEquals(minted().length, 0);
  }
});

Deno.test("unknown target, no session, bad body: refused, no token minted", async () => {
  route(caller(ME), members(FAM), ...admin);
  assertEquals((await handler(post({ target_member_id: "nope" }, auth))).status, 404);
  assertEquals((await handler(post({}, auth))).status, 400);
  assertEquals((await handler(post("not json", auth))).status, 400);
  assertEquals((await handler(post({ target_member_id: KID_MEMBER }))).status, 401);
  route(caller(null), members(FAM), ...admin);
  assertEquals((await handler(post({ target_member_id: KID_MEMBER }, { Authorization: "Bearer bad" }))).status, 401);
  assertEquals(minted().length, 0);
  assertEquals((await handler(new Request("https://fn.test/"))).status, 405);
});
