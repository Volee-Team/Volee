"""Helpers for driving Volee's Supabase API as the @volee.test accounts.

Lives in the repo because the session scratch folder does not survive a
restart. Needs `requests`. Test accounts and their shared password are
documented in docs/doubles-testing-guide.md; the key below is the public
(publishable) anon key the app itself ships with.

    import sys; sys.path.insert(0, "tests/flows"); from vh import *
"""
import os, requests, time, json, datetime as dt
URL = "https://nkkgpoohmndngvivttdc.supabase.co"
KEY = "sb_publishable_UIFcRTrzrhEPpY-wflXhAg_3LAsbqej"
# Shared test-account password: never committed. Set VOLEE_TEST_PASSWORD or keep it in
# tests/.test_password (gitignored).
PWD = os.environ.get("VOLEE_TEST_PASSWORD") or open(os.path.join(os.path.dirname(__file__), "..", ".test_password")).read().strip()
H = {"apikey": KEY, "Content-Type": "application/json"}
tok, uid, results = {}, {}, []

def _email(u): return u if "@" in u else u + "@volee.test"

def signin(u):
    """Password sign-in, cached. Retries through the auth rate limit."""
    if u in tok: return tok[u]
    for _ in range(5):
        r = requests.post(URL + "/auth/v1/token?grant_type=password", headers=H,
                          json={"email": _email(u), "password": PWD})
        if r.status_code == 200:
            j = r.json(); tok[u] = j["access_token"]; uid[u] = j["user"]["id"]; return tok[u]
        print(f"  signin {u}: {r.status_code} {r.text[:80]} — waiting 60s"); time.sleep(60)
    raise RuntimeError("could not sign in " + u)

class _Ids:
    def __getitem__(self, u): signin(u); return uid[u]
U = _Ids()

def hdr(u): return {**H, "Authorization": "Bearer " + signin(u)}

def rpc(u, fn, args=None):
    r = requests.post(URL + "/rest/v1/rpc/" + fn, headers=hdr(u), json=args or {})
    if r.status_code >= 300: raise RuntimeError(f"{fn} as {u}: {r.status_code} {r.text[:300]}")
    return r.json() if r.text else None

def fn(u, name, body):
    """Call an edge function as user u."""
    r = requests.post(URL + "/functions/v1/" + name, headers=hdr(u), json=body)
    if r.status_code >= 300: raise RuntimeError(f"{name} as {u}: {r.status_code} {r.text[:300]}")
    return r.json() if r.text else None

def get(u, table, q):
    r = requests.get(URL + f"/rest/v1/{table}?{q}", headers=hdr(u))
    if r.status_code >= 300: raise RuntimeError(f"get {table} as {u}: {r.status_code} {r.text[:300]}")
    return r.json()

def post(u, table, row):
    r = requests.post(URL + f"/rest/v1/{table}", headers={**hdr(u), "Prefer": "return=representation"}, json=row)
    if r.status_code >= 300: raise RuntimeError(f"post {table} as {u}: {r.status_code} {r.text[:300]}")
    return r.json()[0]

def patch(u, table, q, row):
    r = requests.patch(URL + f"/rest/v1/{table}?{q}", headers={**hdr(u), "Prefer": "return=representation"}, json=row)
    if r.status_code >= 300: raise RuntimeError(f"patch {table} as {u}: {r.status_code} {r.text[:300]}")
    return r.json()

def iso(days): return (dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=days)).isoformat()

def check(name, cond, detail=""):
    results.append((name, bool(cond), detail))
    print(("PASS " if cond else "FAIL ") + name + ("  — " + detail if detail and not cond else ""))

def expect_error(name, call, needle):
    try: r = call(); check(name, False, "no error: " + str(r)[:80])
    except Exception as e: check(name, needle.lower() in str(e).lower(), str(e)[:160])

def matrix():
    print("\n==== MATRIX ====")
    for n, ok, d in results: print(("PASS" if ok else "FAIL"), n, ("" if ok else " — " + d[:200]))
    print(f"\n{sum(1 for _, ok, _ in results if ok)}/{len(results)} passed")
