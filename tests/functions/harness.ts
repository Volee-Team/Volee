// Harness for edge function tests. Nothing here reaches the network.
//
// loadFunction() sets the env vars a function reads at import time, captures
// the handler it passes to Deno.serve (or std serve, via import_map.json),
// and returns it so a test can call it with a Request.
//
// The fake fetch answers every outbound call (Supabase Auth, PostgREST,
// Apple, APNs) from a list of routes. A call no route matches is recorded,
// and test() fails the test for it afterwards: supabase-js catches the throw
// and hands the function an error, so the throw alone would only send the
// function down its error branch.

type Handler = (req: Request) => Response | Promise<Response>;
export type Route = {
  method?: string;
  // Matched against "<host><path>" of the outbound URL, e.g. "/rest/v1/rpc/x".
  path: string | RegExp;
  respond: (req: Request, body: string) => Response | Promise<Response>;
};
export type Call = { method: string; url: URL; headers: Headers; body: string };

export const SUPABASE_URL = "https://project.supabase.test";
export const BASE_ENV: Record<string, string> = {
  SUPABASE_URL,
  SUPABASE_ANON_KEY: "anon-key-for-tests",
  SUPABASE_SERVICE_ROLE_KEY: "service-role-key-for-tests",
};

export const calls: Call[] = [];
const unmatched: string[] = [];
let routes: Route[] = [];

export function route(...r: Route[]) {
  routes = r;
  calls.length = 0;
}

// Deno.test, plus: no outbound call went unanswered during the test.
export function test(name: string, fn: () => Promise<void> | void) {
  Deno.test(name, async () => {
    unmatched.length = 0;
    await fn();
    if (unmatched.length) throw new Error(`unexpected outbound calls:\n  ${unmatched.join("\n  ")}`);
  });
}

export const json = (v: unknown, status = 200) =>
  new Response(JSON.stringify(v), { status, headers: { "content-type": "application/json" } });

globalThis.fetch = async (input: string | URL | Request, init?: RequestInit) => {
  const req = new Request(input, init);
  const url = new URL(req.url);
  const body = req.body ? await req.clone().text() : "";
  calls.push({ method: req.method, url, headers: req.headers, body });
  const target = url.host + url.pathname;
  for (const r of routes) {
    if (r.method && r.method !== req.method) continue;
    const hit = typeof r.path === "string" ? target.endsWith(r.path) : r.path.test(target);
    if (hit) return await r.respond(req, body);
  }
  unmatched.push(`${req.method} ${url}`);
  throw new Error(`unexpected outbound call: ${req.method} ${url}`);
};

export async function loadFunction(name: string, env: Record<string, string> = {}): Promise<Handler> {
  for (const [k, v] of Object.entries({ ...BASE_ENV, ...env })) Deno.env.set(k, v);
  const g = globalThis as { __capturedHandler?: Handler };
  g.__capturedHandler = undefined;
  const realServe = Deno.serve;
  // deno-lint-ignore no-explicit-any
  (Deno as any).serve = (h: Handler) => {
    g.__capturedHandler = h;
    return { finished: Promise.resolve(), shutdown: () => Promise.resolve() };
  };
  try {
    // FUNCTIONS_DIR lets mutations.sh point the tests at a broken copy.
    const dir = Deno.env.get("FUNCTIONS_DIR");
    const url = dir ? new URL(`file://${dir}/${name}/index.ts`) : new URL(`../../supabase/functions/${name}/index.ts`, import.meta.url);
    await import(url.href);
  } finally {
    // deno-lint-ignore no-explicit-any
    (Deno as any).serve = realServe;
  }
  if (!g.__capturedHandler) throw new Error(`${name} never called serve()`);
  return g.__capturedHandler;
}

export const post = (body: unknown, headers: Record<string, string> = {}) =>
  new Request("https://fn.test/", {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });

// Silence the functions' console.error noise; tests assert on responses.
console.error = () => {};

// A PostgREST answer of `list`, shaped the way the client asked: .single() and
// .maybeSingle() ask for one object (406 PGRST116 when there are no rows).
export const rows = (list: unknown[]) => (req: Request) => {
  if ((req.headers.get("accept") ?? "").includes("vnd.pgrst.object")) {
    if (list.length === 1) return json(list[0]);
    return json({ code: "PGRST116", message: "JSON object requested, multiple (or no) rows returned", details: `${list.length} rows`, hint: null }, 406);
  }
  return json(list);
};

// rows(list) only when the query carries every filter given, e.g.
// { id: "eq.<uuid>" }; otherwise no rows. Keeps a fake from answering a query
// the function didn't scope.
export const rowsWhere = (filters: Record<string, string>, list: unknown[]) => (req: Request) => {
  const q = new URL(req.url).searchParams;
  return rows(Object.entries(filters).every(([k, v]) => q.get(k) === v) ? list : [])(req);
};
