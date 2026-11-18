# AnythingLLM Setup (all three machines)

[AnythingLLM](https://anythingllm.com/) Desktop is a private, local-first AI
chat application: it bundles its own Node backend, an embedded vector
database and a document ingestion pipeline, so workspaces of documents
can be chatted against with the LLM backend of your choice (a hosted
provider API, or a local endpoint such as Ollama / LM Studio). It sits
alongside Claude Code, OpenCode and Hermes as another agent runtime, but
is document- rather than repo-shaped.

Installed on **all three machines** — `Andrews-MacBook-Pro-M3`,
`MacBookPro` and `Testers-Virtual-Machine` — as the `anythingllm`
Homebrew cask.

---

## Why a cask, and why not `agentic-config`

**Why not nixpkgs:** there is no attribute. Neither `anythingllm` nor
`anything-llm` exists in nixpkgs at all, so unlike Obsidian (where both
routes ship the same vendor `.app` and the cask wins on narrow margins)
there is no choice to make here.

Cost accepted, same as the other casks: the version floats outside
`flake.lock` — 1.19.0 at the time of writing.

**Why not `agentic-config`:** that is a home-manager flake, and
home-manager cannot install Homebrew casks at all — there is no
mechanism for it to reach `brew bundle`. Casks are a nix-darwin concern,
so the declaration has to live in `darwinConfigurations/`. This is the
same split already applied to Kiro (also an agent client, also a cask,
also declared per-machine rather than upstream): `agentic-config` owns
agent *configuration*, this repo owns agent *packages*.

**Why the config isn't nix-managed either** — this is the part worth
reading before trying, because AnythingLLM *does* have a file-based MCP
config and so looks manageable:

- **The app creates and writes that file itself.** On first backend boot
  it seeds `{"mcpServers":{}}` if the file is absent, and adding or
  deleting a server in the UI rewrites it
  (`removeMCPServerFromConfig` → `writeFileSync`). A read-only store
  symlink collides with both.
- **Everything else isn't file-shaped.** LLM provider, API keys,
  workspaces, embeddings and chat history live in a Prisma SQLite
  database and a `.env` beside it, mutated continuously at runtime.
- **No `include` directive**, so the "managed base + writable local
  overlay" pattern in `docs/patterns.md` doesn't apply — there is no
  slot to overlay into.

So this is the "one tree does both declared config and runtime state"
case from `docs/patterns.md`: the same shape that made Kiro's MCP panel
inert against a managed file, and the same reason `~/.hermes/` is left
alone in `docs/hermes-setup.md`. The trade-off isn't "it can't be
managed" — it's "managing it as a symlink costs you the UI".

One nuance if that trade is ever revisited: **toggling** a server on and
off does *not* write the file (`toggleServerStatus` only starts or kills
the child process), so a managed `anythingllm_mcp_servers.json` would
leave toggle working while breaking add and delete. That is a worse
failure mode than a symlinked Kiro, not a better one — it half-works.

If it *is* revisited, the option to weigh is **seed once, then hands
off** (`docs/patterns.md`) rather than a symlink — which is the route
Kiro took on 18 Nov 2026, once its per-project escape hatch turned out
not to be honoured in multi-root workspaces. Seeding would give a fresh
machine the shared server list while leaving add, delete and toggle all
working, at the cost of nix no longer being authoritative afterwards.
The blocker here is narrower than Kiro's and worth checking first: the
app **seeds the file itself on first boot**, so a nix seed would race
it, and the surrounding SQLite DB holds provider keys that the JSON
alone can't bootstrap. Kiro had neither problem.

If AnythingLLM earns daily-driver status and a `forAnythingLLM` module
in `agentic-config` starts to look worthwhile, note it would inherit
Kiro's caveat: cask-backed apps are invisible to home-manager at
evaluation time, so the module could not assert the binary is present
and would fail **silently** on a machine without the cask.

---

## Storage layout

Everything lives under one app-owned tree. `userData` on darwin is
`~/Library/Application Support/anythingllm-desktop`, and the main process
forks the backend with `STORAGE_DIR` set to `<userData>/storage`:

| Path (under `<userData>/storage/`) | Contents |
| --- | --- |
| `plugins/anythingllm_mcp_servers.json` | MCP server definitions |
| `anythingllm.db` | Prisma SQLite DB — workspaces, settings, chat history |
| `.env` | provider API keys and server settings |
| `hotdir/` | document ingestion drop directory |
| `lancedb/`, `models/`, `vector-cache/` | embedded vector DB and cached models |

**`STORAGE_DIR` is not an escape hatch.** The fork passes
`{...process.env, NODE_ENV:"production", STORAGE_DIR: join(userData,"storage")}`
— the explicit key comes *after* the spread, so it overrides any value
you export. Storage cannot be relocated by environment variable.

None of this is nix-managed on any machine, and none of it should be
committed: the `.env` and the DB both hold credentials.

---

## First launch

The state tree does not exist until the app has been run once — both
cask `zap` paths are absent after a fresh `darwin-rebuild switch`. A
`find` over the storage directory before first launch returns nothing,
which is an absent directory rather than a finding about the layout.

After launching once, confirm the layout:

```bash
find ~/Library/Application\ Support/anythingllm-desktop -maxdepth 3 \
  \( -name '*.json' -o -name '.env' -o -name '*.db' \) 2>/dev/null
```

---

## Updates

Homebrew owns the version here (`onActivation.upgrade = true` on all
three machines), so an in-app updater would fight it — the Obsidian
problem, where a self-replaced bundle leaves cask metadata stale and the
next activation reinstalls over it.

**No `updateDisabled`-style intervention is currently needed.** The
shipped `Contents/Resources/app-update.yml` points electron-updater at

```
https://github.com/electron-vite/electron-vite-react/releases/download/v0.9.9/
```

— the project template the app was scaffolded from, not AnythingLLM's own
releases. The bundled updater therefore cannot pull AnythingLLM builds,
which is consistent with the cask leaving `auto_updates` unset.

Treat that as current-version behaviour, not a guarantee. If a future
build corrects that URL, the symptom will be the Obsidian one: an app
that has updated itself, stale cask metadata, and an activation that
reinstalls over the top. Re-check `app-update.yml` after a major version
bump.

---

## MCP wiring (by hand, per machine)

The file is `<userData>/storage/plugins/anythingllm_mcp_servers.json`,
and the schema is the same `{ "mcpServers": { … } }` shape Claude Code
and Kiro use — so entries can be copied across with no translation:

```json
{
  "mcpServers": {
    "context7": {
      "command": "npx",
      "args": ["-y", "@upstash/context7-mcp"]
    }
  }
}
```

Only the **stdio** shape above is verified here (read out of the app's own
`backend`). The bundled MCP SDK also contains the SSE and streamable-HTTP
transport classes, but that proves nothing — they ship with the SDK
whether AnythingLLM wires them or not, and no remote-transport
construction appears in AnythingLLM's own code. So if you want the
loopback Obsidian server from `docs/mcp-manual.md` here, check the
upstream MCP compatibility docs for the remote-server shape rather than
assuming the Claude Code `url` + `headers` form works.

The canonical shared list is `agentic-config`'s `data/mcp-servers.nix`
(currently `nixos`, `context7`, `aws-documentation`, `headroom`) — read
it there rather than trusting a copy in this file, which will go stale.

Two caveats before wiring any of it up:

- **There is no sync with `agentic-config`.** Adding a server upstream
  does not reach AnythingLLM; it has to be re-added here, per machine.
- **Only wire what you'll use.** The shared list is development-shaped,
  and AnythingLLM is better suited to document chat. Every registered
  server costs tokens on every prompt, since tool descriptions are
  loaded whether called or not — the same reasoning applied to Hermes in
  `docs/hermes-setup.md`.

Prefer adding servers through the UI (Settings → Agent Skills → MCP
Servers) over hand-editing: the app parses the file at boot, and a
hand-edit needs a restart to be picked up.

---

## Uninstall

```bash
brew uninstall --cask anythingllm --zap
```

`--zap` also removes `~/Library/Application Support/anythingllm-desktop`
(the whole storage tree — workspaces, vector DB, keys), the
`com.anythingllm.plist` preferences, and the shared-file-list entries.
Also drop the `"anythingllm"` line from all three files in
`darwinConfigurations/` so it doesn't return on the next activation —
and note the test VM runs `cleanup = "uninstall"`, so there, removing
the declaration is sufficient on its own.

---

## References

- Landing / download: https://anythingllm.com/desktop
- Docs: https://docs.anythingllm.com/
- MCP support: https://docs.anythingllm.com/mcp-compatibility/overview
- Cask: https://formulae.brew.sh/cask/anythingllm
