// apple_jws.ts — verify an App Store Server JWS (notification or transaction)
// with WebCrypto only. 2026-09-23.
//
// Why not @apple/app-store-server-library: its verifier passes under local
// Deno but throws on Supabase's edge runtime (the bundled `jsonwebtoken`
// can't handle EC keys there — the same "ES256 requires curve prime256v1"
// failure seen when signing). Every real Apple notification from 2026-06-20
// to 2026-09-23 was rejected with 401 because of it.
//
// What this checks, in order:
//   1. header.alg is ES256 and x5c carries exactly three certificates;
//   2. x5c[2] is byte-for-byte one of the pinned Apple roots;
//   3. x5c[1] is signed by that root, and x5c[0] by x5c[1] (ECDSA over the
//      DER tbsCertificate, hash per the certificate's signature OID);
//   4. both are within their validity window now;
//   5. the JWS signature verifies with x5c[0]'s public key;
//   6. x5c[0] carries Apple's receipt-signing marker OID and x5c[1] the WWDR
//      intermediate marker OID (as Apple's own library checks).
// The caller still checks bundleId / environment / appAppleId in the payload.

const OID_ECDSA_SHA256 = "1.2.840.10045.4.3.2";
const OID_ECDSA_SHA384 = "1.2.840.10045.4.3.3";
const OID_ECDSA_SHA512 = "1.2.840.10045.4.3.4";
const OID_P256 = "1.2.840.10045.3.1.7";
const OID_P384 = "1.3.132.0.34";
const OID_P521 = "1.3.132.0.35";

type TLV = { tag: number; start: number; end: number; hdr: number };

function tlv(b: Uint8Array, off: number): TLV {
  const tag = b[off];
  let len = b[off + 1], p = off + 2;
  if (len & 0x80) { const n = len & 0x7f; len = 0; for (let i = 0; i < n; i++) len = (len << 8) | b[p++]; }
  return { tag, start: p, end: p + len, hdr: off };
}
function children(b: Uint8Array, t: TLV): TLV[] {
  const out: TLV[] = []; let p = t.start;
  while (p < t.end) { const c = tlv(b, p); out.push(c); p = c.end; }
  return out;
}
function oid(b: Uint8Array, t: TLV): string {
  const v = b.subarray(t.start, t.end); const parts = [Math.floor(v[0] / 40), v[0] % 40]; let acc = 0;
  for (let i = 1; i < v.length; i++) { acc = (acc << 7) | (v[i] & 0x7f); if (!(v[i] & 0x80)) { parts.push(acc); acc = 0; } }
  return parts.join(".");
}
function time(b: Uint8Array, t: TLV): Date {
  const s = new TextDecoder().decode(b.subarray(t.start, t.end));
  const full = t.tag === 0x17 ? ((Number(s.slice(0, 2)) < 50 ? "20" : "19") + s) : s;
  return new Date(`${full.slice(0, 4)}-${full.slice(4, 6)}-${full.slice(6, 8)}T${full.slice(8, 10)}:${full.slice(10, 12)}:${full.slice(12, 14)}Z`);
}
function b64uToBytes(s: string): Uint8Array {
  const b = s.replace(/-/g, "+").replace(/_/g, "/"); return Uint8Array.from(atob(b + "=".repeat((4 - b.length % 4) % 4)), (c) => c.charCodeAt(0));
}
function b64ToBytes(s: string): Uint8Array { return Uint8Array.from(atob(s), (c) => c.charCodeAt(0)); }
function same(a: Uint8Array, b: Uint8Array): boolean { if (a.length !== b.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a[i] ^ b[i]; return d === 0; }

interface Cert { der: Uint8Array; tbs: Uint8Array; sigOid: string; sig: Uint8Array; spki: Uint8Array; curve: string; notBefore: Date; notAfter: Date; extOids: string[] }

// Apple marker extensions (what Apple's own App Store Server Library requires):
// the leaf must be an App Store receipt-signing cert, the intermediate the WWDR CA.
const OID_APPLE_RECEIPT_SIGNING_LEAF = "1.2.840.113635.100.6.11.1";
const OID_APPLE_WWDR_INTERMEDIATE = "1.2.840.113635.100.6.2.1";

function parseCert(der: Uint8Array): Cert {
  const cert = tlv(der, 0); const [tbs, sigAlg, sigBits] = children(der, cert);
  const tbsKids = children(der, tbs); let i = tbsKids[0].tag === 0xa0 ? 1 : 0;
  const validity = tbsKids[i + 3], spki = tbsKids[i + 5];
  const [nb, na] = children(der, validity);
  const spkiAlg = children(der, spki)[0]; const algKids = children(der, spkiAlg);
  const curve = algKids.length > 1 ? oid(der, algKids[1]) : "";
  const sigRaw = der.subarray(sigBits.start + 1, sigBits.end); // skip unused-bits byte
  // X.509 v3 extensions live in the [3] (0xa3) element of tbsCertificate.
  const extOids: string[] = [];
  const extWrap = tbsKids.find((k) => k.tag === 0xa3);
  if (extWrap) {
    const [extSeq] = children(der, extWrap);
    for (const ext of children(der, extSeq)) extOids.push(oid(der, children(der, ext)[0]));
  }
  return { der, tbs: der.subarray(tbs.hdr, tbs.end), sigOid: oid(der, children(der, sigAlg)[0]), sig: sigRaw,
           spki: der.subarray(spki.hdr, spki.end), curve, notBefore: time(der, nb), notAfter: time(der, na), extOids };
}
function curveName(o: string): "P-256" | "P-384" | "P-521" {
  if (o === OID_P256) return "P-256"; if (o === OID_P384) return "P-384"; if (o === OID_P521) return "P-521";
  throw new Error("unsupported curve " + o);
}
function hashFor(o: string): "SHA-256" | "SHA-384" | "SHA-512" {
  if (o === OID_ECDSA_SHA256) return "SHA-256"; if (o === OID_ECDSA_SHA384) return "SHA-384"; if (o === OID_ECDSA_SHA512) return "SHA-512";
  throw new Error("unsupported signature algorithm " + o);
}
/** DER ECDSA-Sig-Value {r, s} → fixed-width r||s for WebCrypto. */
function derSigToRaw(der: Uint8Array, size: number): Uint8Array {
  const seq = tlv(der, 0); const [r, s] = children(der, seq); const out = new Uint8Array(size * 2);
  const put = (t: TLV, at: number) => { let v = der.subarray(t.start, t.end); while (v.length > size && v[0] === 0) v = v.subarray(1); out.set(v, at + size - v.length); };
  put(r, 0); put(s, size); return out;
}
const buf = (u: Uint8Array): ArrayBuffer => u.slice().buffer as ArrayBuffer;
async function importSpki(spki: Uint8Array, curve: string): Promise<CryptoKey> {
  return crypto.subtle.importKey("spki", buf(spki), { name: "ECDSA", namedCurve: curveName(curve) }, false, ["verify"]);
}
async function verifyCertSignedBy(child: Cert, parent: Cert): Promise<boolean> {
  const key = await importSpki(parent.spki, parent.curve);
  const size = parent.curve === OID_P256 ? 32 : parent.curve === OID_P384 ? 48 : 66;
  return crypto.subtle.verify({ name: "ECDSA", hash: hashFor(child.sigOid) }, key, buf(derSigToRaw(child.sig, size)), buf(child.tbs));
}

export async function verifyAppleJws(jws: string, trustedRoots: Uint8Array[]): Promise<Record<string, unknown>> {
  const parts = jws.split("."); if (parts.length !== 3) throw new Error("malformed JWS");
  const header = JSON.parse(new TextDecoder().decode(b64uToBytes(parts[0])));
  if (header.alg !== "ES256") throw new Error("unexpected alg " + header.alg);
  const x5c: string[] = header.x5c ?? []; if (x5c.length !== 3) throw new Error("x5c length " + x5c.length);
  const [leaf, inter, root] = x5c.map((c) => parseCert(b64ToBytes(c)));
  if (!trustedRoots.some((r) => same(r, root.der))) throw new Error("root not trusted");
  // Audit 2026-11-18: Apple roots also sign developer-obtainable certificates
  // (e.g. Apple Pay), so chaining to a root is not enough. Require Apple's
  // App Store marker OIDs on the leaf and intermediate.
  if (!leaf.extOids.includes(OID_APPLE_RECEIPT_SIGNING_LEAF)) throw new Error("leaf is not an App Store receipt-signing certificate");
  if (!inter.extOids.includes(OID_APPLE_WWDR_INTERMEDIATE)) throw new Error("intermediate is not Apple WWDR");
  const now = new Date();
  for (const c of [leaf, inter]) if (now < c.notBefore || now > c.notAfter) throw new Error("certificate outside validity");
  if (!(await verifyCertSignedBy(inter, root))) throw new Error("intermediate not signed by root");
  if (!(await verifyCertSignedBy(leaf, inter))) throw new Error("leaf not signed by intermediate");
  const leafKey = await importSpki(leaf.spki, leaf.curve);
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, leafKey, buf(b64uToBytes(parts[2])), buf(new TextEncoder().encode(`${parts[0]}.${parts[1]}`)));
  if (!ok) throw new Error("JWS signature invalid");
  return JSON.parse(new TextDecoder().decode(b64uToBytes(parts[1])));
}
