// Builds plugins/repo.json for the built-in plugins: every file with its
// SHA-256 and size, so the core can verify downloads before installing.
//
//   node runner/build-repo.mjs            write plugins/repo.json
//   node runner/build-repo.mjs --check    fail if repo.json is out of date (CI)

import { readFile, writeFile } from "node:fs/promises";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { buildEntries, subdirs } from "./repo-lib.mjs";

const SDK = join(dirname(fileURLToPath(import.meta.url)), "..");
const PLUGINS = join(SDK, "plugins");

const entries = await buildEntries((await subdirs(PLUGINS)).map((d) => ({ dir: join(PLUGINS, d), path: d })));

const repo = {
  $schema: "../schema/repo.schema.json",
  schemaVersion: 1,
  name: "Serene built-in providers",
  description: "Metadata providers and playlist importers that ship with Serene. No audio sources.",
  plugins: entries,
};
const text = JSON.stringify(repo, null, 2) + "\n";
const target = join(PLUGINS, "repo.json");

if (process.argv.includes("--check")) {
  const current = await readFile(target, "utf8").catch(() => "");
  if (current.replace(/\r\n/g, "\n") !== text) {
    console.error("plugins/repo.json is out of date. Run: node runner/build-repo.mjs");
    process.exit(1);
  }
  console.log("plugins/repo.json is up to date");
} else {
  await writeFile(target, text);
  console.log(`wrote plugins/repo.json: ${entries.map((e) => `${e.id}@${e.version}`).join(", ")}`);
}
