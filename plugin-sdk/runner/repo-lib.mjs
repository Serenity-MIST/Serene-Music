// Shared helpers for building a repo.json: used by build-repo.mjs,
// export-repo.mjs and sync-bundled.mjs.

import { readFile, readdir } from "node:fs/promises";
import { createHash } from "node:crypto";
import { join } from "node:path";

const TEXT = /\.(js|json|md|txt)$/;

export async function listFiles(dir, prefix = "") {
  const out = [];
  for (const e of await readdir(join(dir, prefix), { withFileTypes: true })) {
    const rel = prefix ? `${prefix}/${e.name}` : e.name;
    if (e.isDirectory()) out.push(...(await listFiles(dir, rel)));
    else out.push(rel);
  }
  return out.sort();
}

/** File bytes with text files normalised to LF, so hashes match across Windows and CI. */
export async function readNormalised(path) {
  const raw = await readFile(path);
  return TEXT.test(path) ? Buffer.from(raw.toString("utf8").replace(/\r\n/g, "\n"), "utf8") : raw;
}

export const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");

/**
 * Builds repo.json plugin entries.
 * @param {{ dir: string, path: string }[]} sources  dir = folder on disk, path = folder name inside the repo
 */
export async function buildEntries(sources) {
  const entries = [];
  for (const { dir, path } of sources) {
    const manifest = JSON.parse(await readFile(join(dir, "manifest.json"), "utf8"));
    const files = [];
    for (const f of await listFiles(dir)) {
      const bytes = await readNormalised(join(dir, f));
      files.push({ path: f, sha256: sha256(bytes), size: bytes.length });
    }
    entries.push({
      id: manifest.id,
      name: manifest.name,
      version: manifest.version,
      description: manifest.description,
      kinds: manifest.kinds,
      path,
      files,
    });
  }
  return entries;
}

/** Subfolders of a folder, sorted. */
export async function subdirs(dir) {
  return (await readdir(dir, { withFileTypes: true })).filter((e) => e.isDirectory()).map((e) => e.name).sort();
}
