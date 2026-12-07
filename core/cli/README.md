# serene (command-line tool)

Proves each PLAN.md build step works with the real modules (no fakes).

```
cd core
set CARGO_TARGET_DIR=target/join
cargo run -p serene-cli -- --data ./serene-data <command>
```

Global options: `--data <dir>` (default `./serene-data`), `--device-name <name>`
(default `CLI`), `--allow-http` (plugin repo on localhost), `-v`/`-vv` (tracing;
`RUST_LOG` overrides). `.env` is found by walking up from the current folder.

Every run: opens `<data>/serene.db`, registers the device, loads plugins, restores
the saved queue. `queue ...` commands save the queue afterwards. Ids are printed in
full so they can be pasted into the next command.

| Step | Commands |
|---|---|
| A2/A3 plugins | `plugin install-dir/available/install/update/remove/list/set`, `repo add/list/remove`, `health`, `search <text> [--plugin id] [--limit N]` |
| A5 catalog | `catalog search/track/enrich/override/clear-override/priority` |
| A4 library | `like`, `unlike`, `liked`, `playlist create/add/list/show`, `folder create/list`, `lib search/list` |
| A6 streams | `play-url <id or words>`, `candidates <id>` |
| A7 queue | `queue play/next/prev/seek/shuffle/repeat/add/play-next/show` |
| A8 insights | `history add <id> [--count --days-ago --ms]`, `stats [--period week/month/year/all]`, `mix daily/all/radio` |
| A9 lyrics | `lyrics <id>` |
| A10 downloads | `dl rules/add/smart/process/list/storage/remove` (`--mobile`, `--not-charging`, `--timeout-secs`) |
| A11 sync | `sync setup/anon/link/status/now/watch/snapshot/snapshots/restore-everything/signout`, `backup export/import`, `secrets setup/unlock/status` |
| A12 local | `local add/scan/list` |
| B4 import | `import-playlist <url> [--show N]` (install the importer plugin and a metadata plugin first) |
| misc | `devices`, `info` |

Notes:
- `sync link <other-data-dir>` is test tooling: it copies `sync.config` and
  `sync.session` (device settings) from another CLI data folder so two folders act as
  two devices on one account. They then share a refresh token; if one side says it is
  signed out, run `sync anon`/`sync link` again.
- Secrets: the key lives only in memory. Set `SERENE_PASSPHRASE` and every run unlocks
  automatically (needed for plugins with secret settings).
- `dl rules` has no `--recent-count`: `DownloadRules` has no such field. Options are
  `--enabled --network --monthly-mobile-cap-mb --include-recent-playlists
  --include-recent-albums --include-liked --include-daily-mixes --recent-days
  --storage-mb --only-while-charging --quality`.
