// delete_account. Rules (supabase/functions/delete_account/index.ts header,
// App Store 5.1.1(v)): the caller can delete only their own account, taken
// from the verified token, never the body. A family owner's deletion also
// removes the kid logins the family provisioned (@kid.volee.local), and never
// a real person's account.
import { assertEquals } from "jsr:@std/assert@1";
import { calls, json, loadFunction, post, route, rows, type Route, test } from "./harness.ts";

const handler = await loadFunction("delete_account");
const ME = "11111111-1111-4111-8111-111111111111";
const KID = "33333333-3333-4333-8333-333333333333";
const REAL_KID = "44444444-4444-4444-8444-444444444444";
const PARENT = "55555555-5555-4555-8555-555555555555";
// A parent whose login happens to be synthetic: the role, not just the email, must say kid.
const ODD_PARENT = "66666666-6666-4666-8666-666666666666";
const FAMILY = "99999999-9999-4999-8999-999999999999";
const emails: Record<string, string> = {
  [KID]: "kidname@kid.volee.local", [REAL_KID]: "a.real.kid@example.com", [PARENT]: "parent@example.com",
  [ODD_PARENT]: "oddparent@kid.volee.local",
};

const caller = (id: string | null): Route => ({
  method: "GET", path: "/auth/v1/user",
  respond: () => id ? json({ id, aud: "authenticated" }) : json({ msg: "bad jwt" }, 401),
});
const family = (owned: boolean): Route[] => [
  // Answer only the query the rule needs: the caller's own family, its members.
  { method: "GET", path: "/rest/v1/family_groups", respond: (req) =>
    rows(owned && new URL(req.url).searchParams.get("owner_id") === `eq.${ME}` ? [{ id: FAMILY, owner_id: ME }] : [])(req) },
  { method: "GET", path: "/rest/v1/family_members", respond: (req) =>
    rows(new URL(req.url).searchParams.get("family_id") === `eq.${FAMILY}` ? [
      { user_id: ME, role: "owner" }, { user_id: KID, role: "kid" }, { user_id: REAL_KID, role: "kid" },
      { user_id: PARENT, role: "parent" }, { user_id: ODD_PARENT, role: "parent" },
    ] : [])(req) },
  { method: "DELETE", path: "/rest/v1/family_groups", respond: () => new Response(null, { status: 204 }) },
];
const admin: Route[] = [
  { method: "GET", path: /\/auth\/v1\/admin\/users\//, respond: (r) => {
    const id = new URL(r.url).pathname.split("/").pop()!;
    return json({ id, email: emails[id] });
  } },
  { method: "DELETE", path: /\/auth\/v1\/admin\/users\//, respond: () => json({}) },
];
const deleted = () => calls.filter((c) => c.method === "DELETE" && c.url.pathname.startsWith("/auth/v1/admin/users/"))
  .map((c) => c.url.pathname.split("/").pop());

test("no session or a bad one: nothing is deleted", async () => {
  route(caller(null), ...family(false), ...admin);
  assertEquals((await handler(post({}))).status, 401);
  assertEquals((await handler(post({}, { Authorization: "Bearer bad" }))).status, 401);
  assertEquals(deleted(), []);
});

test("deletes the caller from the token, whatever the body says", async () => {
  route(caller(ME), ...family(false), ...admin);
  const r = await handler(post({ user_id: PARENT, userId: PARENT, id: PARENT }, { Authorization: "Bearer me" }));
  assertEquals([r.status, await r.json()], [200, { deleted: ME, purged_dependents: [] }]);
  assertEquals(deleted(), [ME]);
  assertEquals(calls.find((c) => c.url.pathname.startsWith("/auth/v1/admin"))!.headers.get("apikey"), "service-role-key-for-tests");
});

test("a family owner takes only the provisioned kid logins along", async () => {
  route(caller(ME), ...family(true), ...admin);
  const r = await handler(post({}, { Authorization: "Bearer me" }));
  assertEquals(await r.json(), { deleted: ME, purged_dependents: [KID] });
  assertEquals(deleted(), [KID, ME]);
  const fam = calls.find((c) => c.method === "DELETE" && c.url.pathname === "/rest/v1/family_groups")!;
  assertEquals(fam.url.searchParams.get("id"), `eq.${FAMILY}`);
});

test("if the caller's own delete fails, it says so", async () => {
  route(caller(ME), ...family(false), admin[0],
    { method: "DELETE", path: /\/auth\/v1\/admin\/users\//, respond: () => json({ msg: "db down" }, 500) });
  assertEquals((await handler(post({}, { Authorization: "Bearer me" }))).status, 500);
});

test("only POST", async () => {
  route();
  assertEquals((await handler(new Request("https://fn.test/"))).status, 405);
});
