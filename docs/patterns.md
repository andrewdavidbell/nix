# Patterns

Recipes for structuring configuration in this repo. Where
`docs/troubleshooting.md` covers *things that break*, this file covers
*shapes* — the way we tend to arrange declarative + writable config so
day-to-day tweaks don't require a `darwin-rebuild`.

---

## Managed base + writable local overlay

### When to use

You want a config file that is:

1. **Declarative and shared** — the shape and defaults live in the
   repo, sync across machines, are visible in git history.
2. **Locally editable per machine** — you can add machine-specific
   settings (new providers, credentials, per-host endpoints) without
   editing the repo or running `darwin-rebuild`.

Home-manager symlinks into `/nix/store/` are always read-only, so the
same file cannot be both managed and locally-writable. The pattern
splits it in two.

### Shape

- **Managed baseline:** the "real" config file, owned by home-manager
  via `xdg.configFile.<path>.source`. Read-only symlink into the Nix
  store. Change it in the repo, apply with `darwin-rebuild switch`.
- **Local overlay:** an *unmanaged* sibling file, writable, off-repo.
  Ensured to exist by a home-manager `activation` script that touches
  an empty JSON object if missing. Loaded via whatever mechanism the
  target tool provides — an env var, a fixed lookup path, etc. Merged
  over the baseline; conflicts resolved by the tool's own precedence
  rules.

The baseline holds the reproducible shared defaults. The overlay
holds the local override you'd otherwise be blocked from making.

### Example: opencode

Opencode's config precedence (docs: `https://opencode.ai/docs/config/`)
loads and **merges** in order (lowest → highest):

1. Remote / `.well-known/opencode`
2. Global — `~/.config/opencode/opencode.json(c)`
3. `OPENCODE_CONFIG` env var — custom file path
4. Project — `opencode.json(c)` in cwd
5. `.opencode/` directories
6. `OPENCODE_CONFIG_CONTENT` env — inline
7. Managed system prefs

The pattern maps to positions 2 (baseline) and 3 (overlay):

- **Baseline:** `~/.config/opencode/opencode.jsonc` — a store symlink
  written by `agentic-config`'s `modules/agents/opencode.nix` via
  `home.file.".config/opencode/opencode.jsonc".text`. Owned by that
  flake, **not** by this repo; change it there and bump the input.
- **Overlay:** `~/.config/opencode/local.jsonc` — writable file
  outside `/nix/store/`. Pointed at by `OPENCODE_CONFIG`, set by the
  same module's `home.sessionVariables`. Seeded to `{}` by its
  `home.activation.opencodeLocalOverlay` script if missing, so
  opencode always finds valid JSON.

Result: to add e.g. a work-machine-only provider, edit
`~/.config/opencode/local.jsonc` directly. No repo edit, no rebuild.
If a setting settles and belongs everywhere, promote it into
`agents.opencode.settings` in `agentic-config`.

### Applying to other tools

The same shape works whenever the target tool supports layered configs
or a custom-path override. Checklist:

1. Confirm the tool merges multiple config sources (not
   last-file-wins-and-replaces-everything). Read its docs for
   precedence order.
2. Identify the *low-precedence* slot for the managed baseline (usually
   a fixed user path like `~/.config/<tool>/config.<ext>`).
3. Identify a *higher-precedence* slot for the overlay — env var,
   `.local.<ext>` sibling, project-local file. Confirm it's optional
   / merged, not required.
4. Wire the baseline via `xdg.configFile` in the home config(s).
5. Wire the overlay via `sessionVariables` (env-var case) or the
   tool's own lookup path.
6. If the tool errors on missing overlay, add a home-manager
   `activation.<name>` script that touches a valid-empty version on
   first activation:

       activation.<name>Overlay = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
         overlay="${homeDirectory}/.config/<tool>/local.<ext>"
         if [ ! -e "$overlay" ]; then
           mkdir -p "$(dirname "$overlay")"
           echo '{}' > "$overlay"
         fi
       '';

### Existing precedent in this repo

- **Claude Code** already uses this shape natively:
  `~/.claude/settings.json` is managed (by the `agentic-config` flake
  input); writable local state lives in `~/.claude/settings.local.json`
  (git-ignored) and `~/.claude.json`. See the "Claude Code" section in
  `CLAUDE.md` for details.
- **Git identity** uses a variant: fixed contents live in the repo
  (`programs.git` in the home configs) and machine-local identity
  lives in `~/.gitconfig.local` via `programs.git.includes`. See the
  "Important Constraints" section in `CLAUDE.md`.
- **Zsh** applies it to the shell itself, in all three home configs:
  `programs.zsh.initContent` is the managed baseline, and a
  `lib.mkAfter` block sources `~/.config/zsh/local.zsh` and
  `~/.config/zsh/secrets.zsh` if they exist. Both are unmanaged and
  off-repo. `mkAfter` is what makes it an overlay rather than just
  another fragment — it lands after antidote, oh-my-posh and the
  aliases, so it can override them. Neither file is seeded at
  activation (step 6 above doesn't apply: a missing `source` target is
  guarded, not an error), so this is a no-op on a machine with
  neither. `secrets.zsh` exists because `home.sessionVariables` is the
  wrong home for a token — home-manager renders it into
  `~/.nix-profile/etc/profile.d/hm-session-vars.sh` in the store,
  which is world-readable, quite apart from this repo being public.

---

## Per-project override (agent harnesses)

Applies to: **Kiro**, **opencode**, **Claude Code**.

### When to use

The overlay pattern above needs a *global* writable slot. When there's
no global overlay, the project-scoped config is the escape hatch: it
outranks the managed global everywhere it exists, costs no rebuild, and
is scoped to the repo you're in.

Reach for this when you want a server or skill off *here* but on
elsewhere. For "off on this machine, always", stay declarative and
change `agentic-config` instead.

> **Kiro was the motivating case for this pattern and no longer is.**
> Until 18 Nov 2026 the claim here was that Kiro's workspace file
> supplied the override slot its read-only global lacked. That claim
> was wrong in the configuration that matters: in a **multi-root
> workspace** (more than one repo open), Kiro does not honour
> `.kiro/settings/mcp.json` at all, so there was no override slot and
> the managed global was the only input — leaving the MCP panel's
> toggle, add *and* delete all broken with no way round it. Kiro's
> global file is now seeded-and-writable (see **Seed once, then hands
> off** below). Per-project Kiro config is still real, but only trust
> it in a single-root workspace. The rest of this section stands for
> opencode and Claude Code.

### Shape

Managed global baseline (store symlink) + a small project-local file
committed to whichever repo needs the deviation. The harness merges
them, project-first.

### Example: disabling one MCP server per harness

| Harness | Project file | Merge granularity | Disable one server | Runtime toggle |
| --- | --- | --- | --- | --- |
| Kiro | `.kiro/settings/mcp.json` — **single-root workspaces only** | whole server entry replaced | `"disabled": true` — restate `command`/`args` | **yes** (global file is writable since 18 Nov 2026) |
| opencode | `opencode.json(c)` in project root | deep, per-key | `{"mcp":{"<name>":{"enabled":false}}}` | no |
| Claude Code | `.mcp.json` + `.claude/settings.json` | whole server entry replaced | `disabledMcpServers` in `.claude/settings.json` | **yes** — `/mcp` |

Three gotchas behind that table:

- **Only opencode deep-merges.** It combines configs per-key, so a
  project file naming just `enabled` inherits `command`/`args` from the
  baseline. Kiro and Claude Code take the winning source's server entry
  wholesale, with no field merging — restate the full entry there.
- **Claude Code's `.mcp.json` can only override, not disable.**
  Switching a server off goes through settings lists, and which list
  depends on provenance: `disabledMcpjsonServers` gates only `.mcp.json`
  entries, while `disabledMcpServers` covers user-scope, plugin and
  connector servers. The servers `agentic-config` provides arrive as
  **plugin** servers (they surface as
  `mcp__plugin_claude-code-home-manager_<name>__<tool>`), so
  `disabledMcpServers` is the one that applies.
- **opencode's project config outranks `OPENCODE_CONFIG`.** Precedence
  is global < `local.jsonc` < project, so a project file beats the
  machine-local overlay, not the other way round.

### Why Claude Code's UI toggle survives being managed

Not luck, and it's the generalisable rule here. Claude Code separates
*declared config* (`~/.claude/settings.json`, which `agentic-config`
manages as a store symlink) from *runtime state* (`~/.claude.json`,
deliberately left writable) — and `/mcp` writes to the latter. Kiro
collapses both roles into `~/.kiro/settings/mcp.json`, which is why
managing that file as a symlink cost the toggle, and why it isn't
managed that way any more.

**The overlay pattern works wherever a tool separates declared config
from runtime state, and fails wherever one file does both.** Check
which of the two you're dealing with before promising yourself a UI
toggle will still work post-activation. When one file does both, you
have three honest choices and no fourth: give up the UI writes
(symlink), give up nix authority after bootstrap (seed once, below), or
give up the declaration entirely (AnythingLLM, Hermes). Rewriting the
file on every activation is *not* a fourth choice — it leaves the UI
apparently working while silently reverting at the next switch.

### Applying to other tools

1. Find the tool's config precedence order and confirm project scope
   outranks the global path we manage.
2. Check merge granularity — per-key or whole-entry. If whole-entry,
   the project file must restate every field, and it will silently
   drift from the baseline when upstream changes.
3. Check whether "disable" is expressible in the same file at all, or
   whether it lives in a separate settings key (the Claude Code case).
4. Commit the project file. Unlike the writable overlay, this one is
   meant to be in version control and shared.

---

## Adding new patterns

When you find yourself using the same structural shape for a second
tool, document it here rather than re-deriving it. Each entry:

1. Uses the **When to use → Shape → Example → Applying to other
   tools** headings so entries are comparable.
2. Names the specific tools it applies to at the top so a Ctrl-F for
   the tool lands on the pattern.
3. Cross-links from the relevant `CLAUDE.md` section with a one-line
   pointer, so future Claude sessions notice the pattern exists.
---

## Seed once, then hands off

Applies to: **Kiro**.

### When to use

The last resort before giving up on declaring a file at all. Use it when
**all** of these hold:

1. One config file holds both declared config and runtime state, so the
   app writes to the very path you want to manage.
2. The format has no `include` directive, so **managed base + writable
   local overlay** cannot apply — there is nothing to layer under.
3. There is no reliable per-project override either, so **per-project
   override** cannot apply as the escape hatch.

Kiro's `~/.kiro/settings/mcp.json` hits all three: the MCP panel writes
it, the format is a flat `{ "mcpServers": … }` with no include, and the
workspace-level file is ignored in a multi-root workspace.

If only (1) and (2) hold and the app's UI writes are expendable, prefer
the store symlink — it keeps nix authoritative. If you need neither the
baseline nor the declaration, prefer unmanaging entirely (the
AnythingLLM and Hermes route). This pattern is the middle option: nix
gets a fresh machine to a correct starting state, then stands down.

### Shape

Two files. The live one is seeded and abandoned; the baseline stays
managed as the drift oracle.

```nix
let
  baseline = (pkgs.formats.json { }).generate "kiro-mcp.json" cfg.mcp.claudeShape;
  target   = "${config.home.homeDirectory}/.kiro/settings/mcp.json";
in {
  # Read-only reference copy, at a path the app does not read.
  home.file.".kiro/settings/mcp.json.nix-baseline".source = baseline;

  home.activation.kiroMcpSeed = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    mcp="${target}"
    if [ -L "$mcp" ]; then
      case "$(readlink "$mcp")" in
        /nix/store/*) $DRY_RUN_CMD rm -f $VERBOSE_ARG "$mcp" ;;
      esac
    fi
    if [ ! -e "$mcp" ]; then
      $DRY_RUN_CMD mkdir -p $VERBOSE_ARG "$(dirname "$mcp")"
      $DRY_RUN_CMD install -m 0644 ${baseline} "$mcp"
    fi
  '';
}
```

Four details that are each load-bearing:

- **`entryAfter [ "linkGeneration" ]`, not `[ "writeBoundary" ]`.** This
  is the one that bites. If the file *used* to be a `home.file` store
  symlink, that symlink is still in place during `writeBoundary` and is
  only removed by `linkGeneration`. Seeding early finds the path
  occupied, skips, and then `linkGeneration` unlinks it — leaving no
  file at all, and the app with no config. The existing
  `opencodeLocalOverlay` uses `writeBoundary` and is safe only because
  its target was never managed.
- **`install -m 0644`, not `cp`.** `cp` from `/nix/store` copies the
  store's read-only `0444` mode, which recreates the exact problem the
  pattern exists to solve. A shell redirect (`cat … > "$f"`) also works
  but can't be wrapped in `$DRY_RUN_CMD`.
- **Clear a leftover store symlink explicitly.** `[ ! -e "$f" ]` is
  false for a *dangling* symlink, so without the `readlink` guard the
  `install` would follow the link and try to write into the store. The
  `case` restricts this to `/nix/store/*` targets so a symlink the user
  made themselves is left alone.
- **Pretty-print the baseline** with `pkgs.formats.json`, never
  `builtins.toJSON`. `toJSON` emits one line, which makes the drift
  diff below a single useless "whole file changed" hunk. The seeded
  file is also meant to be hand-edited.

### Example: checking for drift

Seeding is a one-shot, so later changes to `data/mcp-servers.nix` never
reach an already-seeded machine. **This is the cost of the pattern, not
a bug in it** — the point of the `*.nix-baseline` sibling is to make
that cost visible on demand:

```bash
diff ~/.kiro/settings/mcp.json{,.nix-baseline}
```

Empty output means the live file still matches what nix would write.
Any hunk is either a deliberate local change or an upstream addition
this machine never received, and only you can tell which. To re-adopt
the baseline wholesale, delete the live file and re-activate.

Note the baseline tracks the flake input, so it only moves when
`agentic-config` is bumped in `flake.lock` and activated — the diff is
meaningful per generation, not per upstream commit.

### Applying to other tools

1. Confirm (1)–(3) above genuinely hold. If the format has *any*
   include or import directive, use the writable-overlay pattern
   instead — it keeps nix authoritative, which this does not.
2. Pick a baseline path the app will not read. A `*.nix-baseline`
   suffix next to the real file is discoverable, but verify the app
   reads a specific filename rather than globbing the directory.
3. Order the activation entry after `linkGeneration` if the path was
   ever a `home.file` target, and handle the stale-symlink case.
4. Give the machine an opt-out (`seedMcp = false` for Kiro) so a host
   can decline the baseline without forking the module.
5. Document the drift diff wherever the tool is described — an
   undocumented seed is indistinguishable from a broken symlink to
   whoever finds it next.
