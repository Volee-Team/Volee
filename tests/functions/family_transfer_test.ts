// family_transfer. Rules (supabase/functions/family_transfer/index.ts):
// only the family owner may hand a kid login over to a real email, only for
// a kid login the family provisioned (@kid.volee.local), only once they're
// transferable by age, and a failed record puts the old login back.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { calls, json, loadFunction, post, route, rows, type Route, rowsWhere, test } from "./harness.ts";

const handler = await loadFunction("family_transfer");
const OWNER = "11111111-1111-4111-8111-111111111111";
const STRANGER = "22222222-2222-4222-8222-222222222222";
const KID = "33333333-3333-4333-8333-333333333333";
const FAM = "99999999-9999-4999-8999-999999999999";
const auth = { Authorization: "Bearer caller" };

type World = {
  caller?: string; role?: string; transferable?: boolean; pending?: boolean; taken?: boolean;
  oldEmail?: string; insertFails?: boolean; transfer?: { owner_id: string; status: string };
};
function world(w: World = {}): Route[] {
  const { caller = OWNER, role = "kid", transferable = true, pending = false, taken = false,
    oldEmail = "kidname@kid.volee.local", insertFails = false,
    transfer = { owner_id: OWNER, status: "pending" } } = w;
  return [
    { method: "GET", path: "/auth/v1/user", respond: () => json({ id: caller, aud: "authenticated" }) },
    { method: "GET", path: "/rest/v1/family_members", respond: rowsWhere({ id: "eq.m1" }, [{ id: "m1", family_id: FAM, user_id: KID, role }]) },
    { method: "GET", path: "/rest/v1/family_groups", respond: rowsWhere({ id: `eq.${FAM}` }, [{ id: FAM, owner_id: OWNER }]) },
    { method: "POST", path: "/rest/v1/rpc/family_member_transferable", respond: () => json(transferable) },
    { method: "POST", path: "/rest/v1/rpc/auth_email_taken", respond: () => json(taken) },
    { method: "GET", path: "/rest/v1/family_transfers", respond: (req) =>
      new URL(req.url).searchParams.get("kid_id")
        ? rows(pending ? [{ id: "t-old" }] : [])(req)
        : rows([{ id: "t1", kid_id: KID, old_email: "kidname@kid.volee.local", ...transfer }])(req) },
    { method: "POST", path: "/rest/v1/family_transfers", respond: (req) =>
      insertFails ? json({ message: "insert failed" }, 500) : rows([{ id: "t-new" }])(req) },
    { method: "PATCH", path: "/rest/v1/family_transfers", respond: () => new Response(null, { status: 204 }) },
    { method: "GET", path: `/auth/v1/admin/users/${KID}`, respond: () => json({ id: KID, email: oldEmail }) },
    { method: "PUT", path: `/auth/v1/admin/users/${KID}`, respond: () => json({ id: KID }) },
    { method: "POST", path: "/auth/v1/recover", respond: () => json({}) },
  ];
}
const emailChanges = () => calls.filter((c) => c.method === "PUT" && c.url.pathname.startsWith("/auth/v1/admin/users/"))
  .map((c) => JSON.parse(c.body).email);
const start = (extra: Record<string, unknown> = {}) =>
  post({ action: "start", member_id: "m1", email: "Kid.Real@Example.com ", ...extra }, auth);

test("start: the owner hands the kid login to their real email", async () => {
  route(...world());
  const r = await handler(start());
  assertEquals([r.status, await r.json()], [200, { transfer_id: "t-new", email: "kid.real@example.com", reset_email_sent: true }]);
  assertEquals(emailChanges(), ["kid.real@example.com"]);
  const ins = JSON.parse(calls.find((c) => c.method === "POST" && c.url.pathname === "/rest/v1/family_transfers")!.body);
  assertEquals(ins, { family_id: FAM, kid_id: KID, owner_id: OWNER, new_email: "kid.real@example.com", old_email: "kidname@kid.volee.local" });
  assertEquals(JSON.parse(calls.find((c) => c.url.pathname === "/auth/v1/recover")!.body).email, "kid.real@example.com");
});

test("start: refused without changing any login", async () => {
  const cases: [string, World, Record<string, unknown>, number][] = [
    ["not the owner", { caller: STRANGER }, {}, 403],
    ["a parent, not a kid", { role: "parent" }, {}, 404],
    ["a real person's login", { oldEmail: "someone@example.com" }, {}, 404],
    ["too young", { transferable: false }, {}, 400],
    ["already pending", { pending: true }, {}, 409],
    ["email already used", { taken: true }, {}, 409],
    ["a synthetic email", {}, { email: "x@kid.volee.local" }, 400],
    ["not an email", {}, { email: "nope" }, 400],
    ["no member", {}, { member_id: undefined }, 400],
  ];
  for (const [name, w, extra, status] of cases) {
    route(...world(w));
    assertEquals((await handler(start(extra))).status, status, name);
    assertEquals(emailChanges(), [], name);
  }
});

test("start: if the transfer can't be recorded, the old login comes back", async () => {
  route(...world({ insertFails: true }));
  assertEquals((await handler(start())).status, 500);
  assertEquals(emailChanges(), ["kid.real@example.com", "kidname@kid.volee.local"]);
});

test("cancel: the owner puts the old login back", async () => {
  route(...world());
  const r = await handler(post({ action: "cancel", transfer_id: "t1" }, auth));
  assertEquals([r.status, await r.json()], [200, { cancelled: true }]);
  assertEquals(emailChanges(), ["kidname@kid.volee.local"]);
  const upd = calls.find((c) => c.method === "PATCH")!;
  assertEquals(JSON.parse(upd.body).status, "cancelled");
  assertEquals(upd.url.searchParams.get("id"), "eq.t1");
});

test("cancel: refused for a stranger or a settled transfer", async () => {
  for (const [w, status] of [[{ caller: STRANGER }, 403], [{ transfer: { owner_id: OWNER, status: "accepted" } }, 404]] as [World, number][]) {
    route(...world(w));
    assertEquals((await handler(post({ action: "cancel", transfer_id: "t1" }, auth))).status, status);
    assertEquals(emailChanges(), []);
    assert(!calls.some((c) => c.method === "PATCH"));
  }
});

test("no session, bad body, unknown action", async () => {
  route(...world());
  assertEquals((await handler(post({ action: "start" }))).status, 401);
  assertEquals((await handler(post("not json", auth))).status, 400);
  assertEquals((await handler(post({ action: "other" }, auth))).status, 400);
  route({ method: "GET", path: "/auth/v1/user", respond: () => json({ msg: "bad" }, 401) });
  assertEquals((await handler(start())).status, 401);
  assertEquals(emailChanges(), []);
});
