#!/usr/bin/env node
// Coco (Gradii) over-the-air updates for Windows: the publisher's side.
// The app's side is src-tauri/src/update.rs. Run from the repo, on the Mac:
//
//   node windows/scripts/coco-update.mjs init               once: makes the signing key
//   node windows/scripts/coco-update.mjs version 0.6.2      sets the version everywhere
//   node windows/scripts/coco-update.mjs publish --notes "Leave calendar in the island"
//   node windows/scripts/coco-update.mjs status             what coco.gradii.ai offers now
//
// The key: Ed25519. Its private half lives only in this Mac's Keychain
// (service "coco-update-signing"); its public half is written to
// src-tauri/coco-update-key.pub and built into every Coco. Coco installs only
// a manifest signed by that key, so whoever controls the web server still
// can't push an installer. Lose the key and the laptops have to get one
// installer by hand that carries a new public key.
//
// publish: takes windows/release/Coco-Windows-<version>-setup.exe (and the
// .msi, when it's there) built by scripts/build-coco.ps1, writes the signed
// manifest, uploads all of it to coco.gradii.ai/updates/ over SSH (installers
// first, the manifest last, each swapped in with an atomic rename), then reads
// it back over HTTPS and checks the signature as Coco will.

import { createHash, createPrivateKey, createPublicKey, generateKeyPairSync, sign, verify } from "node:crypto";
import { createReadStream, existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const KEY_FILE = join(root, "src-tauri", "coco-update-key.pub");
const CONF = join(root, "src-tauri", "tauri.conf.json");
const RELEASE = join(root, "release");
const KEYCHAIN_SERVICE = "coco-update-signing";
const KEYCHAIN_ACCOUNT = "ed25519";

const HOST = "coco.gradii.ai";
const SSH_TARGET = process.env.COCO_SSH ?? "u840295705@srv2215.hstgr.io";
const SSH_PORT = process.env.COCO_SSH_PORT ?? "65002";
const SITE_DIR = process.env.COCO_SITE_DIR ?? "domains/coco.gradii.ai/public_html";
const PLATFORM = "windows";

function fail(message) {
  console.error(`\n  ${message}\n`);
  process.exit(1);
}

function run(cmd, args, { input, quiet } = {}) {
  const r = spawnSync(cmd, args, { input, encoding: "utf8", stdio: [input === undefined ? "inherit" : "pipe", "pipe", "pipe"] });
  if (r.error) fail(`${cmd}: ${r.error.message}`);
  if (r.status !== 0 && !quiet) fail(`${cmd} ${args.join(" ")} failed:\n${r.stderr || r.stdout}`);
  return r;
}

const validVersion = (v) => /^\d{1,9}(\.\d{1,9}){1,3}$/.test(v);
const currentVersion = () => JSON.parse(readFileSync(CONF, "utf8")).version;

// ── Key ───────────────────────────────────────────────────────────────────────

function publicKeyB64() {
  if (!existsSync(KEY_FILE)) return null;
  const line = readFileSync(KEY_FILE, "utf8").split("\n").map((l) => l.trim()).find((l) => l && !l.startsWith("#"));
  return line && Buffer.from(line, "base64").length === 32 ? line : null;
}

function publicKeyObject(b64) {
  // Raw 32-byte Ed25519 key → SPKI DER (fixed 12-byte prefix).
  const der = Buffer.concat([Buffer.from("302a300506032b6570032100", "hex"), Buffer.from(b64, "base64")]);
  return createPublicKey({ key: der, format: "der", type: "spki" });
}

function keychainPrivateKey() {
  if (process.platform !== "darwin") fail("The signing key lives in the Mac Keychain: publish from the Mac.");
  const r = run("security", ["find-generic-password", "-s", KEYCHAIN_SERVICE, "-a", KEYCHAIN_ACCOUNT, "-w"], { quiet: true, input: "" });
  if (r.status !== 0) fail(`No signing key in the Keychain (service "${KEYCHAIN_SERVICE}"). Run: node windows/scripts/coco-update.mjs init`);
  return createPrivateKey({ key: Buffer.from(r.stdout.trim(), "base64"), format: "der", type: "pkcs8" });
}

function init() {
  if (process.platform !== "darwin") fail("Run init on the Mac: the key goes in its Keychain.");
  const exists = run("security", ["find-generic-password", "-s", KEYCHAIN_SERVICE, "-a", KEYCHAIN_ACCOUNT], { quiet: true, input: "" }).status === 0;
  if (exists && !process.argv.includes("--force")) {
    fail(`A signing key is already in the Keychain. Replacing it means every laptop needs one installer by hand.\n  Add --force if that is really what you want.`);
  }
  const { publicKey, privateKey } = generateKeyPairSync("ed25519");
  const pkcs8 = privateKey.export({ format: "der", type: "pkcs8" }).toString("base64");
  const raw = publicKey.export({ format: "der", type: "spki" }).subarray(12).toString("base64");
  const args = ["add-generic-password", "-s", KEYCHAIN_SERVICE, "-a", KEYCHAIN_ACCOUNT, "-l", "Coco update signing key", "-w", pkcs8];
  if (exists) args.splice(1, 0, "-U");
  run("security", args, { input: "" });
  writeFileSync(
    KEY_FILE,
    "# Coco's update signing key (Ed25519, public half, Base64). Written by\n" +
      "# `node windows/scripts/coco-update.mjs init`; the private half stays in the\n" +
      "# publisher's Mac Keychain. Without a key line below, Coco's updater is off.\n" +
      raw + "\n",
  );
  console.log(`\n  Signing key made. Private half: Keychain "${KEYCHAIN_SERVICE}". Public half: ${KEY_FILE}`);
  console.log("  Commit coco-update-key.pub: every Coco built from now on trusts this key.\n");
}

// ── Version ───────────────────────────────────────────────────────────────────

function setVersion(v) {
  if (!validVersion(v)) fail(`"${v}" isn't a version like 0.6.2.`);
  const edit = (file, from, to) => {
    const path = join(root, file);
    const text = readFileSync(path, "utf8");
    if (!from.test(text)) fail(`No version found in ${file}.`);
    writeFileSync(path, text.replace(from, to));
  };
  edit("src-tauri/tauri.conf.json", /("version":\s*")[^"]+(")/, `$1${v}$2`);
  edit("package.json", /("version":\s*")[^"]+(")/, `$1${v}$2`);
  edit("Cargo.toml", /(\[workspace\.package\][\s\S]*?\nversion = ")[^"]+(")/, `$1${v}$2`);
  edit("Cargo.lock", /(name = "coucou"\nversion = ")[^"]+(")/, `$1${v}$2`);
  edit("Cargo.lock", /(name = "coucou-hook"\nversion = ")[^"]+(")/, `$1${v}$2`);
  console.log(`\n  Version set to ${v}. Next: build on Windows (scripts\\build-coco.ps1), copy windows\\release\\ back here, then publish.\n`);
}

// ── Publish ───────────────────────────────────────────────────────────────────

function sha256(path) {
  return new Promise((ok, ko) => {
    const h = createHash("sha256");
    createReadStream(path).on("data", (c) => h.update(c)).on("end", () => ok(h.digest("hex"))).on("error", ko);
  });
}

function arg(name) {
  const i = process.argv.indexOf(name);
  return i > 0 ? process.argv[i + 1] : undefined;
}

const ssh = (command) => run("ssh", ["-p", SSH_PORT, "-o", "BatchMode=yes", SSH_TARGET, command]);
const scp = (from, to) => run("scp", ["-P", SSH_PORT, "-o", "BatchMode=yes", "-q", from, `${SSH_TARGET}:${to}`]);
const shq = (s) => `'${String(s).replaceAll("'", "'\\''")}'`;

async function publish() {
  const version = currentVersion();
  if (!validVersion(version)) fail(`tauri.conf.json's version "${version}" isn't plain numbers.`);
  const pub = publicKeyB64();
  if (!pub) fail("No public key in src-tauri/coco-update-key.pub. Run init first, then build.");
  const key = keychainPrivateKey();

  const names = [`Coco-Windows-${version}-setup.exe`, `Coco-Windows-${version}.msi`];
  const files = names.map((n) => join(RELEASE, n)).filter((p) => existsSync(p));
  if (!files.some((p) => p.endsWith("-setup.exe"))) {
    fail(`No ${names[0]} in ${RELEASE}. Build ${version} on Windows (scripts\\build-coco.ps1) and copy windows\\release\\ here.`);
  }

  const assets = [];
  for (const path of files) {
    const name = path.split(/[\\/]/).pop();
    assets.push({ name, url: `https://${HOST}/updates/${version}/${name}`, size: statSync(path).size, sha256: await sha256(path) });
  }
  const manifest = Buffer.from(
    JSON.stringify(
      {
        app: "coco",
        platform: PLATFORM,
        version,
        notes: (arg("--notes") ?? "").trim(),
        page: `https://${HOST}/`,
        published: new Date().toISOString(),
        assets,
      },
      null,
      2,
    ) + "\n",
  );
  const signature = sign(null, manifest, key);
  if (!verify(null, manifest, publicKeyObject(pub), signature)) {
    fail("The Keychain key doesn't match src-tauri/coco-update-key.pub: Coco would refuse this update.");
  }
  const feedDir = join(RELEASE, "feed");
  mkdirSync(feedDir, { recursive: true });
  writeFileSync(join(feedDir, `${PLATFORM}.manifest`), manifest);
  writeFileSync(join(feedDir, `${PLATFORM}.manifest.sig`), signature.toString("base64") + "\n");

  console.log(`\n  Publishing Coco ${version} for Windows to https://${HOST}/updates/`);
  for (const a of assets) console.log(`    ${a.name}  ${(a.size / 1048576).toFixed(1)} MB  sha256 ${a.sha256.slice(0, 16)}…`);

  const dir = `${SITE_DIR}/updates`;
  const vdir = `${dir}/${version}`;
  ssh(`mkdir -p ${shq(vdir)}`);
  const htaccess = join(feedDir, ".htaccess");
  writeFileSync(
    htaccess,
    "# Coco updates (windows/scripts/coco-update.mjs). Signed files only, no listing, never cached.\n" +
      "Options -Indexes\n<IfModule mod_headers.c>\n  Header set Cache-Control \"no-cache, must-revalidate\"\n</IfModule>\n" +
      "<FilesMatch \"\\.php$\">\n  Require all denied\n</FilesMatch>\n",
  );
  const put = (local, remote) => {
    scp(local, `${remote}.part`);
    ssh(`mv -f ${shq(`${remote}.part`)} ${shq(remote)}`);
  };
  put(htaccess, `${dir}/.htaccess`);
  for (const path of files) put(path, `${vdir}/${path.split(/[\\/]/).pop()}`);
  // The signature, then the manifest: a laptop reading in between sees a
  // mismatch and tries again later, never a wrong file.
  put(join(feedDir, `${PLATFORM}.manifest.sig`), `${dir}/${PLATFORM}.manifest.sig`);
  put(join(feedDir, `${PLATFORM}.manifest`), `${dir}/${PLATFORM}.manifest`);

  await status({ expect: version });
}

// ── Status ────────────────────────────────────────────────────────────────────

async function status({ expect } = {}) {
  const get = async (url) => {
    const r = await fetch(url, { headers: { "Cache-Control": "no-cache" }, redirect: "manual" });
    if (r.status !== 200) throw new Error(`HTTP ${r.status} for ${url}`);
    return Buffer.from(await r.arrayBuffer());
  };
  const base = `https://${HOST}/updates/${PLATFORM}.manifest`;
  let manifest, sig;
  try {
    manifest = await get(base);
    sig = await get(`${base}.sig`);
  } catch (e) {
    fail(`coco.gradii.ai doesn't offer an update: ${e.message}`);
  }
  const pub = publicKeyB64();
  const signed = pub && verify(null, manifest, publicKeyObject(pub), Buffer.from(sig.toString().trim(), "base64"));
  const m = JSON.parse(manifest.toString());
  console.log(`\n  coco.gradii.ai offers Coco ${m.version} for ${m.platform} (published ${m.published ?? "?"})`);
  console.log(`  Signature: ${signed ? "valid for this repo's key" : "DOES NOT MATCH this repo's key"}`);
  for (const a of m.assets) {
    const head = await fetch(a.url, { method: "HEAD", redirect: "manual" });
    const size = Number(head.headers.get("content-length"));
    const ok = head.status === 200 && size === a.size;
    console.log(`  ${ok ? "ok " : "BAD"} ${a.name} (${head.status}, ${size} bytes${ok ? "" : `, expected ${a.size}`})`);
    if (!ok) process.exitCode = 1;
  }
  if (!signed || (expect && m.version !== expect)) process.exitCode = 1;
  console.log(process.exitCode ? "\n  Something's off (see above).\n" : "\n  Laptops on Coco with this key will offer the update within 6 hours (or now, with Check now).\n");
}

// ── Main ──────────────────────────────────────────────────────────────────────

const [command, value] = process.argv.slice(2);
switch (command) {
  case "init":
    init();
    break;
  case "version":
    setVersion(value ?? "");
    break;
  case "publish":
    await publish();
    break;
  case "status":
    await status();
    break;
  default:
    console.log(readFileSync(fileURLToPath(import.meta.url), "utf8").split("\n").slice(1, 9).map((l) => l.replace(/^\/\/ ?/, "  ")).join("\n"));
}
