// Adds the sources in this folder (plugins/<name>/) to a plugin repo folder,
// such as the public serene-plugins checkout made by
// plugin-sdk/runner/export-repo.mjs. Run it again after every re-export,
// because export-repo only knows the SDK's own plugins.
//
//   node plugins/publish.mjs [repo folder] [name ...]
//   default repo folder: plugin-sdk/dist/serene-plugins, default: every source here
//
// Each source's CHANGELOG.md ("## 0.3.5" and lines below it, newest first)
// goes into its repo.json entry; the app shows it with an update.
//
// Copies manifest.json, plugin.js and README.md (LF line endings), adds or
// replaces the plugin's entry in repo.json and its row in README.md, then
// re-reads every file in the repo and checks it against repo.json.

import { readFile, writeFile, mkdir, rm, readdir, access } from "node:fs/promises";
import { join, dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { buildEntries, readNormalised, sha256 } from "../plugin-sdk/runner/repo-lib.mjs";
import { loadManifest } from "../plugin-sdk/runner/loader.mjs";
import { readChanges } from "./changes.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const OUT = resolve(process.argv[2] ?? join(HERE, "..", "plugin-sdk", "dist", "serene-plugins"));
const SHIP = ["manifest.json", "plugin.js", "README.md"];

const exists = (p) => access(p).then(() => true, () => false);
const all = (await readdir(HERE, { withFileTypes: true })).filter((e) => e.isDirectory()).map((e) => e.name);
const wanted = process.argv.slice(3);
const names = [];
for (const n of wanted.length ? wanted : all) if (await exists(join(HERE, n, "manifest.json"))) names.push(n);
if (!names.length) throw new Error("no plugin folders to publish");
if (!(await exists(join(OUT, "repo.json")))) throw new Error(`${OUT} has no repo.json`);

const repo = JSON.parse(await readFile(join(OUT, "repo.json"), "utf8"));
let readme = await readFile(join(OUT, "README.md"), "utf8");

for (const name of names) {
  const src = join(HERE, name);
  const { manifest, errors } = await loadManifest(src);
  if (errors.length) throw new Error(`${name}/manifest.json is invalid:\n  ${errors.join("\n  ")}`);
  const clash = repo.plugins.find((p) => p.id === manifest.id && p.path !== name);
  if (clash) throw new Error(`${manifest.id} is already in the repo as ${clash.path}`);

  const dest = join(OUT, name);
  await rm(dest, { recursive: true, force: true });
  await mkdir(dest, { recursive: true });
  for (const f of SHIP) if (await exists(join(src, f))) await writeFile(join(dest, f), await readNormalised(join(src, f)));

  const [entry] = await buildEntries([{ dir: dest, path: name }]);
  // The app shows these before an update: a new version has to say what it changed.
  const changes = await readChanges(join(src, "CHANGELOG.md"));
  if (changes.length && changes[0].version !== entry.version) throw new Error(`${name}/CHANGELOG.md says nothing about ${entry.version}`);
  if (changes.length) entry.changes = changes;
  const i = repo.plugins.findIndex((p) => p.path === name);
  if (i >= 0) repo.plugins[i] = entry;
  else repo.plugins.push(entry);

  const row = `| \`${name}\` | ${entry.name} | ${entry.kinds.join(", ")} | ${entry.version} |`;
  const lines = readme.split("\n");
  const at = lines.findIndex((l) => l.startsWith(`| \`${name}\` |`));
  if (at >= 0) lines[at] = row;
  else {
    let last = -1;
    lines.forEach((l, k) => l.startsWith("| `") && (last = k));
    if (last < 0) throw new Error("README.md has no plugin table");
    lines.splice(last + 1, 0, row);
  }
  readme = lines.join("\n");
  console.log(`${i >= 0 ? "updated" : "added"} ${manifest.id} v${entry.version} -> ${name}/ (${entry.files.length} files)`);
}

await writeFile(join(OUT, "repo.json"), JSON.stringify(repo, null, 2) + "\n");
await writeFile(join(OUT, "README.md"), readme);

// Re-read the whole repo and check every file.
let bad = 0;
let count = 0;
for (const p of repo.plugins) {
  for (const f of p.files) {
    count++;
    const bytes = await readNormalised(join(OUT, p.path, f.path));
    if (sha256(bytes) !== f.sha256 || bytes.length !== f.size) {
      bad++;
      console.error(`MISMATCH ${p.path}/${f.path}`);
    }
  }
}
console.log(`checked ${count} files in ${repo.plugins.length} plugins: ${bad} mismatches`);
if (bad) process.exit(1);
