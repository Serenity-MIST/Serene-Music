// Writes a ready-to-push plugin repo folder: every built-in plugin plus the
// example Internet Archive source, LF line endings, a fresh repo.json, a
// .gitattributes, a README and the LICENSE. Then re-reads the folder and
// checks every hash against repo.json and the schemas.
//
//   node runner/export-repo.mjs                 -> plugin-sdk/dist/serene-plugins/
//   node runner/export-repo.mjs <output folder>

import { readFile, writeFile, mkdir, rm, copyFile } from "node:fs/promises";
import { join, dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { buildEntries, subdirs, listFiles, readNormalised, sha256 } from "./repo-lib.mjs";
import { loadManifest } from "./loader.mjs";
import { validate } from "./schema-check.mjs";

const SDK = join(dirname(fileURLToPath(import.meta.url)), "..");
const OUT = resolve(process.argv[2] ?? join(SDK, "dist", "serene-plugins"));
const REPO_URL = "https://raw.githubusercontent.com/Serenity-MIST/serene-plugins/main/repo.json";

const sources = [
  ...(await subdirs(join(SDK, "plugins"))).map((d) => ({ dir: join(SDK, "plugins", d), path: d })),
  { dir: join(SDK, "examples", "archive-org-source"), path: "archive-org" },
];

await rm(OUT, { recursive: true, force: true });
await mkdir(OUT, { recursive: true });

// Plugin files, normalised to LF.
for (const { dir, path } of sources) {
  for (const f of await listFiles(dir)) {
    const target = join(OUT, path, f);
    await mkdir(dirname(target), { recursive: true });
    await writeFile(target, await readNormalised(join(dir, f)));
  }
}

const entries = await buildEntries(sources.map(({ dir, path }) => ({ dir: join(OUT, path), path })));
const repo = {
  schemaVersion: 1,
  name: "Serene plugins",
  description: "Metadata providers, playlist importers and a free example audio source (Internet Archive) for Serene.",
  plugins: entries,
};
await writeFile(join(OUT, "repo.json"), JSON.stringify(repo, null, 2) + "\n");
await writeFile(join(OUT, ".gitattributes"), "* text eol=lf\n");
await copyFile(join(SDK, "..", "LICENSE"), join(OUT, "LICENSE"));

const table = entries.map((e) => `| \`${e.path}\` | ${e.name} | ${e.kinds.join(", ")} | ${e.version} |`).join("\n");
await writeFile(
  join(OUT, "README.md"),
  `# Serene plugins

Plugins for the Serene music app: metadata providers (song info, covers, lyrics), playlist importers, and one free example audio source (the Internet Archive).

The six metadata and importer plugins are already built into the app. This repo holds their newest versions (reinstall one from here to get updates between app releases) and shows how a source plugin is put together. Each plugin is a folder with a \`manifest.json\` and a \`plugin.js\`. \`repo.json\` lists every file with its SHA-256, and Serene refuses to install anything that does not match.

| Folder | Name | Kind | Version |
|---|---|---|---|
${table}

## Add it to Serene

Open Sources, choose Add repo, and paste this address:

\`\`\`
${REPO_URL}
\`\`\`

## Push this folder to GitHub

You need Git and a GitHub account. Run these in this folder:

\`\`\`sh
git init -b main
git add .
git commit -m "first release"
gh repo create Serenity-MIST/serene-plugins --public --source . --push
\`\`\`

No \`gh\` tool? Create an empty public repo named \`serene-plugins\` on github.com, then:

\`\`\`sh
git remote add origin https://github.com/Serenity-MIST/serene-plugins.git
git push -u origin main
\`\`\`

The repo must be public so the address above works without signing in.

## Updating

This folder is generated from the Serene source, so don't edit it by hand. Re-export it, copy the new files over, and push again. Bumping a plugin's \`version\` makes Serene offer the update.

Licensed as in \`LICENSE\`.
`,
);

// Verify what was written.
let bad = 0;
const fail = (m) => { bad++; console.error("FAIL  " + m); };
const written = JSON.parse(await readFile(join(OUT, "repo.json"), "utf8"));
const repoSchema = JSON.parse(await readFile(join(SDK, "schema", "repo.schema.json"), "utf8"));
for (const e of validate(repoSchema, written)) fail("repo.json: " + e);
for (const p of written.plugins) {
  const { errors } = await loadManifest(join(OUT, p.path));
  for (const e of errors) fail(`${p.path}/manifest.json: ${e}`);
  const onDisk = await listFiles(join(OUT, p.path));
  if (onDisk.join("|") !== p.files.map((f) => f.path).sort().join("|")) fail(`${p.path}: file list differs from repo.json`);
  for (const f of p.files) {
    const bytes = await readFile(join(OUT, p.path, f.path));
    if (bytes.includes(13)) fail(`${p.path}/${f.path}: contains CR`);
    const h = sha256(bytes);
    const ok = h === f.sha256 && bytes.length === f.size;
    console.log(`${ok ? "ok  " : "BAD "} ${h}  ${f.size}  ${p.path}/${f.path}`);
    if (!ok) fail(`${p.path}/${f.path}: hash or size mismatch`);
  }
}
console.log(bad ? `\n${bad} problem(s)` : `\nexported ${written.plugins.length} plugins to ${OUT}`);
process.exit(bad ? 1 : 0);
