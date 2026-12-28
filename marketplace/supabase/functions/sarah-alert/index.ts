// Sends the owner's phone notification for a new Sarah request. Called only by the database (x-cron-secret, checked by check_cron_secret).
// The push has no content, so no customer data ever reaches Apple or Google; the phone shows a fixed text (see /sw.js).
// Its signing key is made here once and kept in Vault (push_key_init / push_key_get, server only).
const env = (k: string) => Deno.env.get(k) ?? "";
const HOST = /^https:\/\/([a-z0-9-]+\.push\.apple\.com|fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|[a-z0-9.-]+\.notify\.windows\.com)\/[!-~]+$/;
const b64 = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const raw = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));

async function newKey(): Promise<{ pub: string; priv: string }> {
  const k = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]) as CryptoKeyPair;
  return { pub: b64(new Uint8Array(await crypto.subtle.exportKey("raw", k.publicKey))), priv: (await crypto.subtle.exportKey("jwk", k.privateKey)).d as string };
}

async function token(aud: string, pub: string, priv: string): Promise<string> {
  const p = raw(pub), key = await crypto.subtle.importKey("jwk", { kty: "EC", crv: "P-256", x: b64(p.slice(1, 33)), y: b64(p.slice(33, 65)), d: priv }, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const enc = (o: unknown) => b64(new TextEncoder().encode(JSON.stringify(o)));
  const head = enc({ typ: "JWT", alg: "ES256" }) + "." + enc({ aud, exp: Math.floor(Date.now() / 1000) + 12 * 3600, sub: "mailto:wecleanitallfl@gmail.com" });
  return head + "." + b64(new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(head))));
}

Deno.serve(async (req: Request) => {
  const SB = env("SUPABASE_URL").replace(/\/$/, ""), KEY = env("SUPABASE_SERVICE_ROLE_KEY"), H = { apikey: KEY, Authorization: "Bearer " + KEY, "Content-Type": "application/json" };
  const given = req.headers.get("x-cron-secret") ?? "";
  if (req.method !== "POST" || !given) return new Response("forbidden", { status: 403 });
  const ok = await fetch(SB + "/rest/v1/rpc/check_cron_secret", { method: "POST", headers: H, body: JSON.stringify({ p: given }) }).catch(() => null);
  if (!ok || !ok.ok || (await ok.json()) !== true) return new Response("forbidden", { status: 403 });
  const rpc = (fn: string, body: unknown) => fetch(SB + "/rest/v1/rpc/" + fn, { method: "POST", headers: H, body: JSON.stringify(body) }).catch(() => null);
  const read = async () => { const x = await rpc("push_key_get", {}); if (!x || !x.ok) return undefined; return await x.json() as { pub: string; priv: string } | null; };
  let key = await read();
  if (key === null) { const k = await newKey(); await rpc("push_key_init", { p_pub: k.pub, p_priv: k.priv }); key = await read(); } // read back: only the first key ever counts
  if (!key) return Response.json({ sent: 0, reason: "no_key" }, { status: 500 });
  const { pub, priv } = key;
  const r = await fetch(SB + "/rest/v1/push_devices?select=id,endpoint&limit=20", { headers: H });
  const devices: { id: string; endpoint: string }[] = r.ok ? await r.json() : [];
  let sent = 0, failed = 0;
  for (const d of devices) {
    if (!HOST.test(d.endpoint)) { failed++; continue; }
    const t = await token(new URL(d.endpoint).origin, pub, priv);
    const s = await fetch(d.endpoint, { method: "POST", redirect: "error", headers: { TTL: "86400", Urgency: "high", Authorization: "vapid t=" + t + ", k=" + pub } }).catch(() => null);
    if (s && s.ok) sent++; else failed++;
    // 404 or 410: that phone removed the app or turned alerts off.
    if (s && (s.status === 404 || s.status === 410)) await fetch(SB + "/rest/v1/push_devices?id=eq." + d.id, { method: "DELETE", headers: H }).catch(() => null);
    else if (!s || !s.ok) console.error("sarah-alert: push failed", s ? s.status : "network");
  }
  return Response.json({ sent, failed });
});
