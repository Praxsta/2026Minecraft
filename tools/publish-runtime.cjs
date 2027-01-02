const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");

const names = ["relay.lua", "navigation.lua", "survey.lua", "updater.lua", "sha256.lua", "launcher.lua"];
const legacyBridge = "8b3969e196fec53fbc7e458ad648435a15a0a72e";
function releaseText(name, source) {
  let text = source.replace(/\r\n/g, "\n");
  // Keep active, rollback and staged releases together on a 1 MB computer.
  if (["navigation.lua", "relay.lua", "survey.lua"].includes(name)) {
    if (/\[=*\[|\\(?:z|\n)/.test(text)) throw new Error(`Review multiline Lua before compacting ${name}`);
    text = text.replace(/^[ \t]+/gm, "");
  }
  if (Buffer.byteLength(text) > 131072) throw new Error(`Invalid release file: ${name}`);
  return text;
}
function build({ root = path.join(__dirname, ".."), out = path.join(root, "site"), version, publishedAt, bridgeVersion } = {}) {
  version ??= execFileSync("git", ["rev-parse", "HEAD"], { cwd: root, encoding: "utf8" }).trim();
  publishedAt ??= new Date(execFileSync("git", ["show", "-s", "--format=%cI", "HEAD"],
    { cwd: root, encoding: "utf8" }).trim()).toISOString();
  if (!/^[a-f0-9]{40}$/.test(version) || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(publishedAt) ||
      !Number.isFinite(Date.parse(publishedAt)) || bridgeVersion !== undefined &&
      (!/^[a-f0-9]{40}$/.test(bridgeVersion) || bridgeVersion === version)) throw new Error("Invalid release commit or date");
  if (fs.existsSync(out) && fs.readdirSync(out).length) throw new Error("Release output directory must be empty");
  const files = {};
  const contents = {};
  let total = 0;
  for (const name of names) {
    const source = path.join(root, "turtle", name);
    const stat = fs.lstatSync(source);
    if (!stat.isFile() || stat.isSymbolicLink() || stat.size < 1 || stat.size > 262144) {
      throw new Error(`Invalid release file: ${name}`);
    }
    const text = releaseText(name, fs.readFileSync(source, "utf8"));
    const bytes = Buffer.from(text, "utf8");
    total += bytes.length;
    contents[name] = bytes;
    files[name] = { bytes: bytes.length, sha256: createHash("sha256").update(bytes).digest("hex") };
  }
  if (total > 524288) throw new Error("Release exceeds 512 KiB");
  const launcher = contents["launcher.lua"].toString("utf8");
  if (launcher.includes("]========]")) throw new Error("Launcher conflicts with installer bundle delimiter");
  const installer = `local release_sha256 = (function()\n${contents["sha256.lua"]}\nend)()\n` +
    `local release_updater = (function()\n${contents["updater.lua"]}\nend)()\n` +
    `local launcher_source = [========[${launcher}]========]\n` +
    fs.readFileSync(path.join(root, "turtle", "install.lua"), "utf8");
  const manifest = { schema_version: 1, version, published_at: publishedAt, minimum_launcher: 1,
    survey_protocol: 1, demolition_protocol: 1, building_protocol: 1, support_protocol: 1, factory_protocol: 1,
    direct_protocol: 1, central_protocol: 1, storage_protocol: 1, bay_protocol: 1, equipment_protocol: 1, fitting_protocol: 1,
    crop_protocol: 1, rice_protocol: 1, agriculture_protocol: 1, field_protocol: 1, peat_protocol: 1, bed_protocol: 1,
    slime_protocol: 1, mining_nether_protocol: 1,
    portal_protocol: 1, casting_protocol: 1, ignition_protocol: 1,
    empty_depot_protocol: 1, depot_topup_protocol: 1, depot_merge_protocol: 1, workbench_freight_protocol: 1,
    warehouse_protocol: 1, update_manifest_protocol: 2,
    ...(bridgeVersion ? { legacy_bridge: bridgeVersion } : {}), files };
  let bridge;
  const bridgeContents = {};
  if (bridgeVersion) {
    const bridgeFiles = {};
    let bridgeTotal = 0;
    for (const name of names.filter(name => name !== "survey.lua")) {
      const bytes = Buffer.from(execFileSync("git", ["show", `${bridgeVersion}:turtle/${name}`],
        { cwd: root, encoding: "utf8", maxBuffer: 262144 }).replace(/\r\n/g, "\n"), "utf8");
      if (bytes.length < 1 || bytes.length > 131072) throw new Error(`Invalid bridge file: ${name}`);
      bridgeTotal += bytes.length;
      bridgeContents[name] = bytes;
      bridgeFiles[name] = { bytes: bytes.length, sha256: createHash("sha256").update(bytes).digest("hex") };
    }
    if (bridgeTotal > 524288) throw new Error("Bridge exceeds 512 KiB");
    bridge = { schema_version: 1, version: bridgeVersion, minimum_launcher: 1, update_manifest_protocol: 2,
      published_at: new Date(execFileSync("git", ["show", "-s", "--format=%cI", bridgeVersion],
        { cwd: root, encoding: "utf8" }).trim()).toISOString(), files: bridgeFiles };
  }
  const release = path.join(out, "releases", version);
  fs.mkdirSync(release, { recursive: true });
  fs.mkdirSync(path.join(out, "turtle"));
  for (const name of names) {
    fs.writeFileSync(path.join(release, name), contents[name]);
    fs.writeFileSync(path.join(out, "turtle", name), contents[name]);
  }
  fs.copyFileSync(path.join(root, "turtle", "tracker.lua"), path.join(out, "turtle", "tracker.lua"));
  const json = JSON.stringify(manifest) + "\n";
  fs.writeFileSync(path.join(release, "manifest.json"), json);
  fs.writeFileSync(path.join(out, "release.json"), json);
  if (bridge) {
    const directory = path.join(out, "releases", bridge.version);
    fs.mkdirSync(directory);
    for (const [name, bytes] of Object.entries(bridgeContents)) fs.writeFileSync(path.join(directory, name), bytes);
    fs.writeFileSync(path.join(directory, "manifest.json"), JSON.stringify(bridge) + "\n");
  }
  fs.writeFileSync(path.join(out, "install.lua"), installer);
  fs.writeFileSync(path.join(out, "index.html"),
    "2026Minecraft runtime downloads. Source and setup: https://github.com/Praxsta/2026Minecraft\n");
  return manifest;
}
if (require.main === module) {
  const manifest = build({ bridgeVersion: legacyBridge });
  console.log(`Staged reviewed runtime release ${manifest.version} (${manifest.published_at})`);
}
module.exports = { build, legacyBridge, releaseText };
