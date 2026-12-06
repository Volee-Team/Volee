// A fake Apple certificate chain, made fresh with openssl for each run, so the
// storekit_notifications tests can sign App Store notifications the way Apple
// does (ES256 JWS, x5c = [leaf, WWDR intermediate, root]) without any real
// Apple key. Nothing here is committed: keys live in a temp dir.

const LEAF_MARKER = "1.2.840.113635.100.6.11.1"; // App Store receipt signing
const WWDR_MARKER = "1.2.840.113635.100.6.2.1"; // Apple WWDR intermediate

export type Chain = { rootDer: Uint8Array; x5c: string[]; leafKey: CryptoKey };

async function openssl(dir: string, ...args: string[]) {
  const out = await new Deno.Command("openssl", { args, cwd: dir, stdout: "piped", stderr: "piped" }).output();
  if (!out.success) throw new Error(`openssl ${args.join(" ")}: ${new TextDecoder().decode(out.stderr)}`);
}
const b64 = (u: Uint8Array) => btoa(String.fromCharCode(...u));

// expiredLeaf: the leaf's validity ended in 2020 (signed with `openssl ca`,
// which, unlike `x509 -req`, takes explicit dates).
export async function makeChain(opts: { leafMarker?: boolean; interMarker?: boolean; expiredLeaf?: boolean } = {}): Promise<Chain> {
  const { leafMarker = true, interMarker = true, expiredLeaf = false } = opts;
  const dir = await Deno.makeTempDir({ prefix: "fake-apple-" });
  try {
    await Deno.writeTextFile(`${dir}/ext.cnf`, [
      "[inter]", "basicConstraints=critical,CA:true", ...(interMarker ? [`${WWDR_MARKER}=ASN1:NULL`] : []),
      "[leaf]", "basicConstraints=critical,CA:false", ...(leafMarker ? [`${LEAF_MARKER}=ASN1:NULL`] : []), "",
    ].join("\n"));
    for (const k of ["root", "inter", "leaf"]) {
      await openssl(dir, "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", `${k}.key`);
    }
    await openssl(dir, "req", "-x509", "-new", "-key", "root.key", "-subj", "/CN=Fake Apple Root", "-days", "2", "-sha256", "-out", "root.pem");
    for (const [k, ca] of [["inter", "root"], ["leaf", "inter"]]) {
      await openssl(dir, "req", "-new", "-key", `${k}.key`, "-subj", `/CN=Fake ${k}`, "-out", `${k}.csr`);
      if (k === "leaf" && expiredLeaf) {
        await Deno.writeTextFile(`${dir}/index.txt`, "");
        await Deno.writeTextFile(`${dir}/serial`, "02\n");
        await Deno.writeTextFile(`${dir}/ca.cnf`, [
          "[ca]", "default_ca=d", "[d]", "database=index.txt", "new_certs_dir=.", "serial=serial",
          "policy=p", "default_md=sha256", "unique_subject=no", "[p]", "commonName=supplied", "",
        ].join("\n"));
        await openssl(dir, "ca", "-batch", "-notext", "-config", "ca.cnf", "-cert", "inter.pem", "-keyfile", "inter.key",
          "-in", "leaf.csr", "-startdate", "20200101000000Z", "-enddate", "20200102000000Z",
          "-extfile", "ext.cnf", "-extensions", "leaf", "-out", "leaf.pem");
        continue;
      }
      await openssl(dir, "x509", "-req", "-in", `${k}.csr`, "-CA", `${ca}.pem`, "-CAkey", `${ca}.key`, "-set_serial", "1",
        "-days", "2", "-sha256", "-extfile", "ext.cnf", "-extensions", k, "-out", `${k}.pem`);
    }
    const der: Record<string, Uint8Array> = {};
    for (const k of ["leaf", "inter", "root"]) {
      await openssl(dir, "x509", "-in", `${k}.pem`, "-outform", "DER", "-out", `${k}.der`);
      der[k] = await Deno.readFile(`${dir}/${k}.der`);
    }
    await openssl(dir, "pkcs8", "-topk8", "-nocrypt", "-in", "leaf.key", "-outform", "DER", "-out", "leaf.p8");
    const leafKey = await crypto.subtle.importKey("pkcs8", await Deno.readFile(`${dir}/leaf.p8`),
      { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
    return { rootDer: der.root, x5c: [b64(der.leaf), b64(der.inter), b64(der.root)], leafKey };
  } finally {
    await Deno.remove(dir, { recursive: true });
  }
}

const b64url = (s: string) => btoa(s).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");

export async function signJws(payload: unknown, chain: Chain): Promise<string> {
  const input = `${b64url(JSON.stringify({ alg: "ES256", x5c: chain.x5c }))}.${b64url(JSON.stringify(payload))}`;
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, chain.leafKey, new TextEncoder().encode(input)));
  return `${input}.${b64url(String.fromCharCode(...sig))}`;
}
