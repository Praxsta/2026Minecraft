const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");

const names = ["relay.lua", "navigation.lua", "survey.lua", "updater.lua", "sha256.lua", "launcher.lua"];
function build({ root = path.join(__dirname, ".."), out = path.join(root, "site"), version, publishedAt } = {}) {
  version ??= execFileSync("git", ["rev-parse", "HEAD"], { cwd: root, encoding: "utf8" }).trim();
  publishedAt ??= new Date(execFileSync("git", ["show", "-s", "--format=%cI", "HEAD"],
    { cwd: root, encoding: "utf8" }).trim()).toISOString();
  if (!/^[a-f0-9]{40}$/.test(version) || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(publishedAt) ||
      !Number.isFinite(Date.parse(publishedAt))) throw new Error("Invalid release commit or date");
  if (fs.existsSync(out) && fs.readdirSync(out).length) throw new Error("Release output directory must be empty");
  const files = {};
  const contents = {};
  let total = 0;
  for (const name of names) {
    const source = path.join(root, "turtle", name);
    const stat = fs.lstatSync(source);
    if (!stat.isFile() || stat.isSymbolicLink() || stat.size < 1 || stat.size > 131072) {
      throw new Error(`Invalid release file: ${name}`);
    }
    const bytes = Buffer.from(fs.readFileSync(source, "utf8").replace(/\r\n/g, "\n"), "utf8");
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
    survey_protocol: 1, files };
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
  fs.writeFileSync(path.join(out, "install.lua"), installer);
  fs.writeFileSync(path.join(out, "index.html"),
    "2026Minecraft runtime downloads. Source and setup: https://github.com/Praxsta/2026Minecraft\n");
  return manifest;
}
if (require.main === module) {
  const manifest = build();
  console.log(`Staged reviewed runtime release ${manifest.version} (${manifest.published_at})`);
}
module.exports = { build };
