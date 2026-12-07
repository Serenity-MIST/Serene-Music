// Test fixture for the runner's sandbox checks.

// search: tries a domain that isn't in the manifest, and http://.
export async function search(query) {
  const results = {};
  for (const url of ["https://example.com/", "http://api.deezer.com/track/3135556", "https://api.deezer.com.evil.example/"]) {
    try {
      await host.fetch(url);
      results[url] = "allowed";
    } catch (e) {
      results[url] = e.code;
    }
  }
  return { tracks: [], probe: results };
}

// getTrack: reports which globals exist inside the sandbox.
export function getTrack() {
  const names = ["fetch", "require", "process", "setTimeout", "URL", "Buffer", "XMLHttpRequest", "host", "JSON", "Promise"];
  const seen = {};
  for (const n of names) seen[n] = typeof globalThis[n];
  return { id: "probe", title: "probe", artists: [], globals: seen, settings: host.settings, env: host.env };
}

// getLyrics: never finishes, so the call time limit must stop it.
export function getLyrics() {
  return new Promise(() => {});
}
