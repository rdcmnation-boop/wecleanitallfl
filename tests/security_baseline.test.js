// Security Baseline 001 guards for the public website (node --test).
// 1) Only the public (publishable / anon) Supabase key may reach the browser; no other secret may sit in any file.
// 2) The owner's security alert has text in both languages.
// 3) The CI workflow runs every test suite before anything is published.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.join(__dirname, "..");
const SKIP = new Set([".git", "node_modules"]);
function files(dir, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (SKIP.has(e.name)) continue;
    const p = path.join(dir, e.name);
    if (e.isDirectory()) files(p, out);
    else if (/\.(js|mjs|ts|html|json|webmanifest|sql|sh|yml|yaml|md|txt|toml|env)$/i.test(e.name) || e.name.startsWith(".env")) out.push(p);
  }
  return out;
}

// Kinds of secret that must never be committed. The messages name the kind only, never the value.
const SECRET_KINDS = [
  ["Supabase secret key", /sb_secret_[A-Za-z0-9_-]{10,}/],
  ["Anthropic API key", /sk-ant-[A-Za-z0-9_-]{10,}/],
  ["Stripe secret or restricted key", /\b(sk|rk)_(live|test)_[A-Za-z0-9]{10,}/],
  ["Stripe webhook secret", /whsec_[A-Za-z0-9]{10,}/],
  ["AWS access key", /AKIA[0-9A-Z]{16}/],
  ["Google API key", /AIza[0-9A-Za-z_-]{35}/],
  ["GitHub token", /\b(ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})/],
  ["Slack token", /xox[baprs]-[A-Za-z0-9-]{10,}/],
  ["Twilio auth token or key", /\bSK[0-9a-f]{32}\b/],
  ["Resend API key", /\bre_[A-Za-z0-9]{8,}_[A-Za-z0-9]{8,}/],
  ["private key", /-----BEGIN [A-Z ]*PRIVATE KEY-----/],
  ["database URL with a password", /postgres(?:ql)?:\/\/[^\s"'/:@]+:[^\s"'@]+@/],
];

function jwtRole(tok) {
  try { return JSON.parse(Buffer.from(tok.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"), "base64").toString()).role; }
  catch (e) { return "unreadable"; }
}

test("no secret of any known kind is in the repository", () => {
  const found = [];
  for (const f of files(ROOT)) {
    const s = fs.readFileSync(f, "utf8");
    for (const [kind, re] of SECRET_KINDS) if (re.test(s)) found.push(path.relative(ROOT, f) + ": " + kind);
    // Any JWT must be an anon key; a service_role (or other) JWT is a secret.
    for (const m of s.matchAll(/eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g)) {
      const role = jwtRole(m[0]);
      if (role !== "anon") found.push(path.relative(ROOT, f) + ": JWT with role " + role);
    }
  }
  assert.deepStrictEqual(found, []);
});

test("the browser gets only the publishable Supabase key", () => {
  for (const cfg of ["app/config.js", "demo/app/config.js"]) {
    const p = path.join(ROOT, cfg);
    if (!fs.existsSync(p)) continue;
    const s = fs.readFileSync(p, "utf8");
    const m = s.match(/SUPABASE_ANON_KEY:\s*"([^"]*)"/);
    assert.ok(m, cfg + " has SUPABASE_ANON_KEY");
    const k = m[1];
    assert.ok(k === "" || k.startsWith("sb_publishable_") || jwtRole(k) === "anon", cfg + ": key must be publishable/anon");
    assert.ok(!/service_role|SERVICE_ROLE|sb_secret_/.test(s), cfg + " must not mention a service key");
  }
});

test("no browser file asks for the service role key", () => {
  const browser = files(ROOT).filter((f) => /\.(js|html)$/.test(f) && !f.includes(path.join("marketplace", "supabase", "functions")) && !f.includes(path.join("tests", "")));
  const bad = browser.filter((f) => /SUPABASE_SERVICE_ROLE_KEY/.test(fs.readFileSync(f, "utf8"))).map((f) => path.relative(ROOT, f));
  assert.deepStrictEqual(bad, []);
});

test("the owner security alert has text in Spanish and English", () => {
  const s = fs.readFileSync(path.join(ROOT, "app/i18n.js"), "utf8");
  assert.strictEqual((s.match(/\bn_security_alert:/g) || []).length, 2);
});

test("CI runs the website tests and every database test suite", () => {
  const p = path.join(ROOT, ".github/workflows/tests.yml");
  assert.ok(fs.existsSync(p), "tests workflow exists");
  const s = fs.readFileSync(p, "utf8");
  for (const needle of ["node --test", "marketplace/supabase/test/run_tests.sh", "guest_booking_test.sh", "trusted_device_test.sh", "supabase/security-baseline-001/test/run.sh"])
    assert.ok(s.includes(needle), "tests.yml runs " + needle);
});

test("publishing waits for the tests", () => {
  const s = fs.readFileSync(path.join(ROOT, ".github/workflows/pages.yml"), "utf8");
  assert.match(s, /needs:\s*tests/);
  assert.match(s, /uses:\s*\.\/\.github\/workflows\/tests\.yml/);
});
