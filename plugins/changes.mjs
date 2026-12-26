// Reads a source's CHANGELOG.md: "## <version>" headings, newest first, with
// plain lines ("- ...") below each.

import { readFile } from "node:fs/promises";

/** The newest versions only: repo.json is fetched each time the app starts. */
const MOST = 10;

export function parseChanges(text) {
  const out = [];
  for (const raw of text.split(/\r?\n/)) {
    const head = /^## v?(\S+)/.exec(raw);
    if (head) out.push({ version: head[1], lines: [] });
    else if (out.length && raw.trim()) out.at(-1).lines.push(raw.trim().replace(/^[-*] /, ""));
  }
  return out.filter((c) => c.lines.length).slice(0, MOST).map((c) => ({ version: c.version, text: c.lines.join("\n") }));
}

/** [] when the source has no changelog. */
export async function readChanges(path) {
  const text = await readFile(path, "utf8").catch((e) => {
    if (e.code === "ENOENT") return "";
    throw e;
  });
  return parseChanges(text);
}
