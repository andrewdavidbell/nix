# Nix Configuration Repository

This repository manages macOS system and user configurations using Nix flakes, nix-darwin, and home-manager.

## Repository Structure

```
.
├── flake.nix                    # Main flake definition with inputs and outputs
├── flake.lock                   # Flake lock file
├── darwinConfigurations/        # System-level configurations (per machine)
│   ├── Andrews-MacBook-Pro-M3.nix
│   ├── MacBookPro.nix           # Work machine (lean profile; OS user adbell)
│   └── Testers-Virtual-Machine.nix
├── homeConfigurations/          # User-level configurations (per user/machine)
│   ├── adbell.nix
│   ├── MacBookPro.nix           # Lean home config for the work machine
│   └── tester.nix
└── darwinModules/               # Reusable Darwin modules
    └── nix-homebrew.nix
```

## Key Patterns and Conventions

### Configuration File Structure

All configuration files follow a functional pattern:

**Darwin configurations:**
```nix
{ inputs, username, ... }@flakeContext:
let
  darwinModule = { config, lib, pkgs, ... }: {
    # Configuration here
  };
in
inputs.nix-darwin.lib.darwinSystem {
  modules = [ darwinModule ];
  system = "aarch64-darwin";
}
```

**Home configurations:**
```nix
{ inputs, username, homeDirectory, ... }@flakeContext:
let
  homeModule = { config, lib, pkgs, ... }: {
    # Configuration here
  };
  nixosModule = { ... }: {
    home-manager.users.${username} = homeModule;
  };
in
(
  (inputs.home-manager.lib.homeManagerConfiguration {
    modules = [ homeModule ];
    pkgs = inputs.nixpkgs.legacyPackages.aarch64-darwin;
  }) // { inherit nixosModule; }
)
```

**Darwin modules:**
```nix
{ inputs, username, ... }@flakeContext:
{ config, lib, pkgs, ... }: {
  # Module configuration
}
```

### Integration Pattern

- Darwin configurations import home-manager configurations via `inputs.self.homeConfigurations.${username}.nixosModule`
- This creates a tight coupling where each Darwin configuration has a corresponding home configuration for its user
- The `flakeContext` pattern passes `inputs` and user-specific parameters throughout the configuration

### System Configuration

- **Architecture:** `aarch64-darwin` (Apple Silicon)
- **Darwin state version:** `6`
- **Home-manager state version:** `"26.05"`
- **Experimental features:** Flakes and nix-command are always enabled
- **Nixpkgs config:** Unfree packages are allowed (`allowUnfree = true`)

### Package Management

- **Nix packages:** Use `pkgs.*` for packages available in nixpkgs (preferred). Always check nixpkgs before reaching for a Homebrew brew.
- **Homebrew brews:** Last resort — only for CLI tools genuinely absent from nixpkgs or requiring special compilation
- **Homebrew casks:** For GUI applications, particularly those with auto-update mechanisms
- **Homebrew settings:**
  - Auto-update enabled
  - Auto-upgrade enabled
  - Cleanup differs per machine. The **test VM** uses `"uninstall"` — on each activation `brew bundle --cleanup` uninstalls **any** formula or cask not in the declared config (and not a dependency of one), keeping only the declared Brewfile and its dependency closure. **Production** uses `"none"`: `brew bundle cleanup` (used by both `"uninstall"` and `"zap"`) miscomputes the `omlx` custom-tap dependency closure, tries to remove `omlx`'s deps, and aborts every activation — so undeclared formulae are pruned manually there with `brew autoremove` (which respects `omlx`). The VM avoids this by excluding `omlx`.

### Philosophy

- Minimal tools installed natively to macOS; prefer Docker containers for development environments
- Exceptions made for small Python or TypeScript projects (tools like `uv` are configured natively)

### VS Code

VS Code is installed as the `visual-studio-code` Homebrew cask on every machine — not
via `pkgs.vscode` and not via `programs.vscode`. Extensions, `settings.json`,
keybindings, and snippets are **not** managed by home-manager; VS Code's built-in
Settings Sync (backed by the user's GitHub account) owns that state and syncs it
across machines. Editing settings via the UI therefore persists, and nothing in this
repo touches `~/Library/Application Support/Code/User/settings.json` or
`~/.vscode/extensions/`.

Why not nix: home-manager renders `settings.json` as a read-only symlink, which
conflicts with both the UI's write path and Settings Sync — both silently fight the
symlink. Settings Sync is the better fit for user preferences edited interactively;
nix is best for state you want frozen and diffed in git.

On a fresh machine, install the cask via `darwin-rebuild switch`, then sign in to
Settings Sync to pull down extensions and settings.

### Obsidian

Obsidian is the `obsidian` Homebrew cask on all three machines — **not**
`pkgs.obsidian` and **not** `programs.obsidian`. It was the nix package on the M3
and the test VM until 11 Oct 2026.

**The reason it was moved is not the reason to keep it there.** It was moved on a
suspicion that nixpkgs' build was behind a UI bug (text in search fields
rendering at the wrong size). That was wrong — the cask reproduced the bug
exactly, and the real cause was a theme defect, recorded at the end of this
section. Do not cite "the nix build is broken on macOS" when revisiting this.

What nixpkgs actually does on darwin (`pkgs/by-name/ob/obsidian/package.nix`) is
`cp -R` the vendor's `.app` out of the **official** `Obsidian-${version}.dmg` —
the same artefact Homebrew fetches — and wrap two binaries:

```nix
cp -R ${appname}.app $out/Applications
makeWrapper …/MacOS/Obsidian     $out/bin/obsidian
makeWrapper …/MacOS/obsidian-cli $out/bin/obsidian-cli
```

So the nix route is not a rebuild and not a re-signed bundle; it is the same
vendor app in a different place. Both options work. The cask wins on narrow
margins, not principle:

- **`/Applications` proper**, where macOS expects an app that registers the
  `obsidian://` URL scheme and is found by Spotlight and "Open With", rather than
  a `copyApps` duplicate under `~/Applications/Home Manager Apps/`.
- **Tracks upstream.** The cask had 1.14.4 while nixpkgs pinned 1.13.7.
- **Matches `MacBookPro.nix`**, which was already on the cask, so all three
  machines agree.

Costs accepted in exchange: the version floats outside `flake.lock`, and
`obsidian-cli` is no longer on `$PATH` (only the nix derivation wraps it). If
either matters more than the above, reverting is a small change — drop the cask
from both darwin configs and restore `programs.obsidian.enable = true` in
`adbell.nix` and `tester.nix`. Note that reverting today is a **downgrade** of an
app that has already opened the vaults.

**Leave `"updateDisabled": true` in `~/Library/Application Support/obsidian/obsidian.json`.**
Homebrew owns the version here (`onActivation.upgrade = true`), so the in-app
updater must stay off: if the app replaced its own bundle, Homebrew's cask
metadata would go stale and the next activation would reinstall over it. "It
self-updates" is therefore *not* an argument for the cask on these machines —
the updater is deliberately disabled.

Nothing under `~/Library/Application Support/obsidian/` or inside the vaults
(`~/Library/Mobile Documents/iCloud~md~obsidian/Documents`, reachable via the
`ob` alias) is nix-managed either way, so the switch was invisible to plugins and
notes. The **Local REST API with MCP** plugin that backs the Obsidian MCP server
is installed in-app, and its API key is per-install — see `docs/mcp-manual.md`.

#### The search-field font-size bug (theme, not packaging)

Symptom: text typed into search and other UI input fields renders at the wrong
size, in the `My Notes` vault only — the one vault on the **LYT Mode** theme.

Cause: `theme.css:5410` sets `font-size: var(--font-normal)`, but
`--font-normal` is a font-**weight** token (`theme.css:408`, `--font-normal: 400`,
alongside `--font-thin`/`--font-light`/`--font-medium`). It resolves to
`font-size: 400` — a unitless non-zero length, invalid CSS. Arriving via `var()`
it cannot be rejected at parse time, so it is *invalid at computed-value time*
instead; `font-size` is inherited, so it computes to `inherit` and the inputs
take their container's size. Being the file's last such rule, it also overrides
the theme's own correct rule at `theme.css:3041`.

Fixed by a per-vault CSS snippet. The canonical copy lives in this repo at
`obsidian/snippets/fix-lyt-mode-input-font-size.css`; it is **copied** into each
affected vault by hand, not symlinked by home-manager:

```bash
VAULT="$HOME/Library/Mobile Documents/iCloud~md~obsidian/Documents/My Notes"
mkdir -p "$VAULT/.obsidian/snippets"
cp obsidian/snippets/fix-lyt-mode-input-font-size.css "$VAULT/.obsidian/snippets/"
```

Then enable it in Settings → Appearance → CSS snippets (reload, toggle on).

**Per-machine scope.** Both halves of the fix live inside the vault — the file in
`.obsidian/snippets/`, the enable flag in `.obsidian/appearance.json`
(`enabledCssSnippets`). So any machine opening the **same** iCloud vault inherits
both automatically once iCloud syncs; restart Obsidian there if it was already
running. A machine with its own separate vault on LYT Mode needs the copy
command above run against that vault. Check which vaults are registered and what
theme each uses before assuming:

```bash
python3 -c 'import json,os;print("\n".join(v["path"] for v in json.load(open(os.path.expanduser("~/Library/Application Support/obsidian/obsidian.json")))["vaults"].values()))'
```

Why copied and not `home.file`: home-manager renders a read-only store symlink,
and this target is inside iCloud Drive (which handles symlinks poorly) in a
directory Obsidian itself writes to — the snippet toggle records state in
`appearance.json`, and the UI offers a delete that would fail against a store
path. Same managed-file trade-off as elsewhere in this repo, resolved the other
way because the app owns the directory.

Updating the theme does not help: LYT Mode is abandoned at 1.9.1 (Jan 2024) and
the installed copy is byte-identical to current `nickmilo/LYT-Mode@main`, bug
included.

### Discord

Discord is the `discord` Homebrew cask on `Andrews-MacBook-Pro-M3` and the test
VM, replacing `pkgs.discord` (dropped 23 Dec 2026). Not on `MacBookPro` — lean
work profile, and it was never declared there.

Like Obsidian and unlike AnythingLLM, there *is* a nixpkgs attribute, so this is
a choice between two working routes. What nixpkgs does on darwin
(`pkgs/applications/networking/instant-messengers/discord/darwin.nix`) is `undmg`
the **official** `Discord.dmg` — the same artefact Homebrew fetches — `cp -r` the
`.app` out of it, and wrap one binary:

```nix
cp -r "${desktopName}.app" $out/Applications
makeWrapper "$out/Applications/Discord.app/Contents/MacOS/Discord" "$out/bin/Discord" \
  --run ${lib.getExe disableBreakingUpdates} \
```

So, as with Obsidian, the nix route is not a rebuild and not a re-signed bundle.
**Unlike Obsidian, the deciding factor is not cosmetic.**

#### The forced-update wall, and why the nix mitigation doesn't fire

Discord enforces client updates server-side: an outdated client is locked out of
the app entirely, not merely nagged. nixpkgs knows this, which is what that
`--run` is for — `disable-breaking-updates.py` writes
`"SKIP_HOST_UPDATE": true` into
`~/Library/Application Support/discord/settings.json` on each launch, so the
pinned client keeps working.

**That guard only runs when Discord is started via `$out/bin/Discord`.** Opening
the app from Finder, Spotlight or the Dock execs
`Discord.app/Contents/MacOS/Discord` directly and never touches the wrapper —
which is how a GUI chat client is actually launched. Verified on the M3 before
the switch: `settings.json` was last written 10 Oct 2025 and contained no
`SKIP_HOST_UPDATE` key at all, so the mitigation had never once run. The nix
route's answer to the forced-update wall was therefore not in effect, and
clearing a lockout meant `nix flake update` on Discord's schedule rather than
your own. At the switch, nixpkgs pinned **0.0.413** against the cask's
**0.0.429**.

**Migration check, per machine.** `SKIP_HOST_UPDATE` lives in unmanaged user
state, so if a machine *did* ever launch through the wrapper the flag survives
the switch and will stop the cask's Discord updating itself — the one thing the
cask is here to do. The M3 was clean; check before assuming the VM is:

```bash
grep -c SKIP_HOST_UPDATE ~/Library/Application\ Support/discord/settings.json
```

Remove the key if present (Discord rewrites the rest of the file itself).

#### Do not disable the updater here — the Obsidian rule is inverted

The Obsidian section says to keep `"updateDisabled": true` because Homebrew owns
the version there. **Do not carry that across.** The `discord` cask is marked
`auto_updates`, and nix-darwin renders a plain string cask as `cask discord`
with no `greedy` option (`homebrew.casks.*.greedy` defaults to
`homebrew.greedyCasks`, unset in this repo). `brew bundle` skips auto-updating
casks when upgrading, so despite `onActivation.upgrade = true` Homebrew installs
Discord once and then leaves it alone; Discord's own updater keeps it current,
which is the arrangement the forced-update wall demands. There is no stale-cask-
metadata conflict of the kind Obsidian's `updateDisabled` exists to prevent.

Setting `greedy = true` on this cask would re-create that fight — Homebrew would
start overwriting a bundle the app also updates. Leave it off.

#### Costs accepted

- The version floats outside `flake.lock`, as with every cask here.
- No `Discord` binary on `$PATH` — only the nix derivation wraps one. It was
  never a useful CLI, and launching through it is what *failed* to happen above.
- **The nixpkgs client mods are gone:** `withVencord`, `withEquicord`,
  `withMoonlight` and `withOpenASAR` are `override` flags on the nix package
  with no cask equivalent. None were enabled here, but this is the one real
  reason to revert — reverting means restoring `pkgs.discord` to
  `adbell.nix`/`tester.nix` and dropping the cask from both darwin configs, and
  accepting the launch-path problem above.

Nothing under `~/Library/Application Support/discord/` is nix-managed either
way, so the switch was invisible to logins, servers and settings.

### Shell Environment

The following shell configuration is captured in `homeConfigurations/adbell.nix`:

- **`home.sessionPath`:** `~/.local/bin` (uv, and Go's `GOBIN` — see below)
- **`shellAliases`:** `ic` (iCloud Drive), `ob` (Obsidian vault), `src` (local source tree)
- **`initContent`:** NVM initialisation, `vm()` neovim config selector, `genpass()`, `kdrill()` exam shell, 1Password SSH-agent/biometric env, the k3s `op://` ref, 1Password plugins source

All three home configs end `initContent` with a **machine-local overlay** —
a `lib.mkAfter` block that sources `~/.config/zsh/local.zsh` and
`~/.config/zsh/secrets.zsh` when they exist. Both files are unmanaged, created
by hand per machine (like `~/.gitconfig.local`), and guarded, so a machine with
neither is unaffected. `local.zsh` is for on-the-fly aliases/functions/PATH bits
that either graduate into the repo later or stay machine-specific; `secrets.zsh`
(chmod 600) is for tokens that must be a literal value in the environment —
never `home.sessionVariables`, which renders into a world-readable store path.
`mkAfter` is load-bearing: it puts the overlay after antidote, oh-my-posh and
the aliases, so it can override them. See `docs/patterns.md`.

#### oh-my-posh theme is vendored, not `useTheme`

`oh-my-posh/powerlevel10k_rainbow.omp.json` is a **copy of the upstream theme
from oh-my-posh 29.14.0**, carrying one local change: a `kubectl` segment in the
right-hand block, inserted immediately after `aws`.

It is vendored because the upstream theme has no kubectl segment and a theme
shipped in the package is a read-only store path, so it cannot be extended in
place. `settings`, `useTheme` and `configFile` are **mutually exclusive** —
home-manager asserts if more than one is set — so gaining a single segment means
owning the whole file.

**Both places must move together.** `adbell.nix` and `tester.nix` set
`configFile`; `MacBookPro.nix` has `enableZshIntegration = false` for the Kiro
prompt guard and writes the path by hand into `programs.zsh.initContent`, so it
does *not* follow the option. Changing one and not the other silently diverges
that machine's prompt. After any change, confirm all three agree:

```bash
for c in adbell tester MacBookPro; do
  nix eval --raw ".#homeConfigurations.$c.config.home.file.\"./.zshrc\".text" \
    | grep -o '\-\-config [^ )"]*'
done
```

On an oh-my-posh version bump, diff the vendored file against
`${pkgs.oh-my-posh}/share/oh-my-posh/themes/powerlevel10k_rainbow.omp.json`;
only the kubectl insertion should show. The file is otherwise byte-identical to
29.14.0 so that diff stays meaningful — keep it that way.

Two things verified about the segment, so they don't get re-litigated:

- **It hides itself** when there is no current context (empty `~/.kube/config`
  or none at all), so machines with no clusters see no change.
- **It never execs `kubectl`.** Tested with a decoy `kubectl` first on `$PATH`:
  never called, ~20 ms render. oh-my-posh parses the kubeconfig directly, so
  the `parse_kubeconfig` property is unnecessary here and, importantly, the
  prompt does not invoke kuberlr on `MacBookPro` on every draw.

Colour comes from `background_templates`: red `#cc0000` for a context
containing `prod`/`production`, amber `#a56e00` for `stag`/`test`/`dev`,
otherwise Kubernetes blue `#316ce6`. Those are substring matches on the context
name — if a cluster is named in a way that doesn't carry its environment, it
renders blue, which reads as "not production" and would be misleading. Add the
name to the templates rather than relying on the default.

Also note the theme is a **flake input by path**, so a new or renamed theme file
must be `git add`ed before it is visible to `nix build` — an untracked file
fails evaluation with `Path '...' is not tracked by Git`.

### Go toolchain

`programs.go.enable` is set in all three home configs, each with the same
`programs.go.env` block redirecting Go's paths onto XDG locations:

```nix
GOPATH     = "${homeDirectory}/.local/share/go";
GOBIN      = "${homeDirectory}/.local/bin";
GOMODCACHE = "${homeDirectory}/.cache/go/mod";
GOCACHE    = "${homeDirectory}/.cache/go/build";
```

Go's own default is `GOPATH=~/go`, which puts a module cache and a bin directory
at the top level of `$HOME`. Since modules (Go 1.11) that tree holds nothing but
cache and binaries, so it belongs alongside the rest of the CLI tooling in
`~/.cache` and `~/.local/share`.

Three things are easy to get wrong here:

- **Use `programs.go.env`, not `home.sessionVariables`.** The module writes
  `~/Library/Application Support/go/env` on darwin (it branches on
  `isDarwin`; the `xdg.configFile."go/env"` path is Linux-only), which is where
  Go reads `GOENV` from. That applies to every invocation, not just ones
  inheriting an interactive shell.
- **`GOCACHE` must be named explicitly.** Go resolves it via
  `os.UserCacheDir()`, which on darwin returns `~/Library/Caches` and **ignores
  `XDG_CACHE_HOME`**. Setting XDG variables alone will not move it.
- **Never set `GOROOT`.** The toolchain derives it from the store path of its own
  binary. `MacBookPro.nix` previously set it to `${pkgs.go}/libexec`, a path
  nixpkgs does not create — the real root is `${pkgs.go}/share/go` — so the
  variable pointed at nothing and would have gone stale on every version bump
  regardless.

Consequence worth knowing: `~/Library/Application Support/go/env` becomes a
read-only store symlink, so `go env -w` will fail. Override per-shell with a real
environment variable (which outranks the file), or change the config here. This
is the usual managed-file trade-off — see **Patterns** below — but Go has no
writable overlay slot, so there is no local-override file to reach for.

### AWS CLI

The AWS CLI is the `awscli` Homebrew **formula** on all three machines, replacing
`pkgs.awscli2` (dropped 23 Nov 2026). The formula is declared in each darwin config's
`brews`, so the version floats outside `flake.lock` (`brew bundle` upgrades it on
activation); it is a bottled formula, not a build from source. Do not re-add
`pkgs.awscli2` alongside it — two `aws` binaries on `$PATH` is exactly what this
change removed. On the cleanup-`"none"` machines, `brew uninstall`/`autoremove` is
still manual if the formula is ever dropped. `~/.aws/config` is deliberately **not** managed by home-manager — it is a machine-local
file, created by hand on each machine (same handling as `~/.gitconfig.local`).

The reason is that this repo is public and the SSO fields in `~/.aws/config` (AWS
account IDs, SSO start URL / instance ID) are classified by AWS as *sensitive but not
secret*. They do not grant access on their own, but publishing them lowers the recon
cost for anyone targeting the account (enumeration, phishing that name-drops the
account, cross-account policy abuse where trust is by account ID alone). Runtime SSO
state under `~/.aws/sso/cache/` and `~/.aws/cli/cache/` is also off-repo — it contains
bearer tokens and is populated by `aws sso login`.

Do not add `xdg.configFile."aws/config"` (or a rendered-template equivalent) to this
repo without first moving the account IDs and SSO start URL into an off-repo file
read at activation time. The AWS config format has no native `include` directive, so
the "managed base + writable local overlay" pattern below does not apply directly.

### Google Cloud SDK (gcloud)

All three home configs install gcloud through the `withExtraComponents` wrapper
rather than bare `pkgs.google-cloud-sdk`, currently with one component:

```nix
(pkgs.google-cloud-sdk.withExtraComponents [
  pkgs.google-cloud-sdk.components.gke-gcloud-auth-plugin
])
```

**`gcloud components install` and `gcloud components update` do not work here**
and never will — the SDK lives in a read-only store path, so gcloud's own
component manager has nothing it can write to. Two consequences:

- **Components come from the wrapper**, added to all three configs together.
  Enumerate what's available with
  `nix eval --impure --json --expr 'builtins.attrNames (builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.aarch64-darwin.google-cloud-sdk.components'`.
  Ignore the per-platform variants (`*-darwin-arm` etc.) — name the bare
  component and nixpkgs selects the right one.
- **The SDK version is whatever nixpkgs pins**, bumped by `nix flake update`,
  not by gcloud. `gcloud components list` will cheerfully report a newer
  upstream release and offer the update command; that report is accurate about
  upstream and irrelevant here.

`gke-gcloud-auth-plugin` is the credential helper `kubectl` execs for GKE
clusters (`kubectl` has refused in-tree GCP auth since 1.26). It has to be a
standalone binary on `$PATH`, which is what the wrapper achieves — it is not
something gcloud provides as a subcommand.

#### `kubectl` is not nix-managed (and shouldn't be)

`kubectl` comes from the container runtime's GUI install on both machines, and
the two differ in a way that matters:

- **M3** — Docker Desktop, via `/usr/local/bin/kubectl` symlinked into
  `/Applications/Docker.app/`. A plain, static binary.
- **Work machine** — Rancher Desktop's `~/.rd/bin/kubectl`, which is **not
  kubectl**. It is a symlink to [`kuberlr`](https://github.com/flavio/kuberlr),
  a shim that asks the cluster's API server for its version, downloads a
  matching client into `~/.kuberlr/`, and execs that. `~/.rd/bin` is on
  `home.sessionPath`, so it wins over the nix profile.

**Expected consequence, not a fault:** the first `kubectl` command against a new
cluster pauses to download a client (e.g. `1.35.8-gke.1225000` against GKE).
Observed on the work machine 6 Oct 2026 on the first `kgno` after the GKE auth
plugin landed. It also means a *successful* download is positive evidence the
auth plugin is working — kuberlr cannot learn the server version without
authenticating first, so a missing plugin fails before any download happens.

**Do not add `pkgs.kubectl`.** It would be inert on both machines — shadowed by
`~/.rd/bin` on the work machine and by `/usr/local/bin` on the M3 — so it adds a
declared-but-unused binary and a second version to reason about, while fixing
nothing. Version-matching is also the behaviour you want against GKE, where
managed upgrades move the server under you and kubectl tolerates only ±1 minor
of skew.

The real cost to accept: kubectl's version is undeclared and outside the flake
lock on both machines. When diagnosing anything kubectl-shaped, establish which
binary is winning *before* touching this repo:

```bash
which -a kubectl && readlink -f "$(which kubectl)" && ls ~/.kuberlr/*/ 2>/dev/null
```

#### Context switching

`pkgs.kubectx` is in all three profiles, providing both `kubectx` (switch cluster
context) and `kubens` (switch default namespace) from the one package — there is
no separate `pkgs.kubens`. Interactive fuzzy selection works because
`programs.fzf` is already enabled in all three configs; without `fzf` on `$PATH`
both commands still function but degrade to printing the list rather than
offering a picker.

Unlike `kubectl`, these are **not** shadowed by Rancher or Docker Desktop —
neither ships them — so the nix copy is the one that runs.

The oh-my-zsh `kubectl` plugin (loaded via antidote in all three configs)
supplies the `k*` aliases such as `kgno` → `kubectl get nodes` and `kcuc` →
`kubectl config use-context`. It does not provide `kubectx`/`kubens` themselves,
which is why the package is declared here.

#### Shell completion

Nothing in this repo declares kubectl completion — it arrives with that same
oh-my-zsh `kubectl` plugin, which on every shell start backgrounds

```zsh
zf_mv -f -- =( kubectl completion zsh 2> /dev/null ) "$ZSH_CACHE_DIR/completions/_kubectl"
```

What this repo *does* supply is the directory it writes into: the `lib.mkBefore`
block in each home config exports `ZSH_CACHE_DIR="$HOME/.cache/zsh"` and
`mkdir -p`s `completions/`, and that path lands first on `fpath`. Delete the
`mkBefore` block and completion silently stops — the plugin has nowhere to write.

Three consequences:

- **It is a cache, one shell behind.** The regeneration is asynchronous (`&|`),
  so the current shell loads the *previous* snapshot. The first shell opened
  after a kubectl version change completes against the old client's flags; the
  one after that is correct.
- **`k` completes as `kubectl`** because `complete_aliases` is off (zsh's
  default, and oh-my-zsh doesn't change it) — zsh expands the alias before
  completion, so no extra `compdef` is needed.
- **Silent-failure mode on `MacBookPro`.** `kubectl` there is kuberlr, so the
  generator runs through the shim. stderr is discarded and `zf_mv` moves the
  file *regardless of exit status*, so a kuberlr failure (no reachable cluster
  and nothing cached in `~/.kuberlr/`) caches an **empty** `_kubectl` and
  completion just stops with no error. Check
  `wc -l ~/.cache/zsh/completions/_kubectl` (healthy: ~200 lines) before
  suspecting the plugin or this repo — full recipe in the Troubleshooting
  section below.

`kubectx`/`kubens` completion needs no wiring either, but comes a different way:
nixpkgs' kubectx runs `installShellCompletion completion/*` over upstream's
`_kubectx.zsh` / `_kubens.zsh`, both of which carry real `#compdef` headers, so
they install to `share/zsh/site-functions` in the profile — already on `fpath`.
Note `_kubectx.zsh`'s header is `#compdef kubectx kctx=kubectx`, so it also
claims the `kctx` command name (completing context names, which is harmless).
If these don't complete, the likely cause is that the generation adding
`pkgs.kubectx` hasn't been activated on that machine — check
`ls /etc/profiles/per-user/<user>/bin | grep kubectx` before looking anywhere
else.

#### Exam drill shell (`kdrill`)

`adbell.nix` and `tester.nix` render `bash/k8s-drill.bashrc` to
`~/.config/bash/k8s-drill.bashrc` and define a `kdrill()` function in
`programs.zsh.initContent` that launches bash against it. It exists for CKA /
CKAD / CKS practice, where the exam hands you a plain bash terminal.

**Why a separate shell rather than drilling in zsh.** The oh-my-zsh `kubectl`
plugin (above) injects ~100 `k*` aliases that do not exist in the exam
environment, so every drill run in the normal shell trains a reflex that fails
on the day. Behavioural divergences compound it: bash word-splits unquoted
scalars and zsh does not (so `kubectl … $do` passes one argument in zsh and
three in bash), zsh arrays are 1-based against bash's 0-based, zsh's `nomatch`
aborts on a failed glob where bash passes the pattern through, and `**` works
natively in zsh but needs `shopt -s globstar` in bash. The rcfile deliberately
leaves `globstar` off to match the exam.

**`pkgs.bashInteractive`, not `bash` off `$PATH`.** `/bin/bash` on macOS is
3.2.57 (2007) and predates what `kubectl completion bash` needs. Naming the
store path also pins the drill shell to the locked version rather than whatever
activation last put on `$PATH`.

**The kubeconfig is machine-local and off-repo.** `KUBECONFIG` is pinned to
`~/.kube/drill.config`, which is **not** in this repo — it carries cluster
credentials and this repo is public (same handling as `~/.aws/config`). Create
it per machine, lab context only:

```bash
kubectl config view --minify --flatten --context=<lab-context> \
  > ~/.kube/drill.config && chmod 600 ~/.kube/drill.config
```

That pinning is the safety rail, not a convenience: `$now`
(`--force --grace-period 0`) is defined **only** in the drill shell, and force
deletion against a real cluster skips graceful shutdown — on a StatefulSet it
breaks the at-most-one-pod-per-identity guarantee and can corrupt a volume. A
drill shell that cannot see a production context cannot make that mistake. The
zsh side deliberately defines only `do` (as an array, per the splitting rule
above) in the unmanaged `~/.config/zsh/local.zsh`, never `now`.

Note the file is a point-in-time snapshot: recreate the lab cluster and its
credentials rotate, so regenerate it.

**Not in `MacBookPro.nix`** — lean work profile, and not a sync target per
Modification Guidelines 7.

### Ansible

`pkgs.ansible` in `adbell.nix` and `tester.nix` is the **full ansible bundle**
(13.7.0), not bare ansible-core, so `community.general`, `ansible.posix` and
`ansible.utils` are all already present — as is the `netaddr` that
`ansible.utils`' `ipaddr`/`ipwrap` filters need. Not in `MacBookPro.nix`
(lean work profile, and the clusters it talks to are personal).

Two things that look broken and aren't:

- **`readlink -f $(which ansible)` lands in the *ansible-core* store path**,
  which makes the install look core-only. Expected — the bundle ships
  collections and no executables, so the profile symlinks `bin/ansible` from
  the core derivation it propagates. Check
  `ansible-galaxy collection list` for the truth.
- **`pip install netaddr` has no effect**, and never needed doing. Ansible
  runs on a private nix Python whose import path is hard-coded in
  `bin/.ansible-wrapped`, with `PYTHONNOUSERSITE` exported. See the
  Troubleshooting entry below — the general rule covers every nix-installed
  Python application, not just this one.

**Do not `ansible-galaxy collection install`.** Galaxy copies land in
`~/.ansible/collections` and take precedence over the bundled ones, putting
the versions you actually run outside `flake.lock`. Keep that directory
absent. If a collection genuinely needs adding, extend the bundle in nix.

`K3S_TOKEN` is exported in `initContent` as an `op://` reference, for the
`k3s-ansible` playbooks in the `turingpi` repo. It is a *reference*, not the
secret — safe in this public repo, but it only resolves under
`op run`/`op inject`; a bare `ansible-playbook` receives the literal
`op://...` string. It is the only such reference left in `adbell.nix` and its
`tester.nix` mirror: the `FLUXCD_TOKEN`/`FLUXCD_USERNAME` pair that used to sit
beside it was dropped from both on 13 Nov 2026. `pkgs.fluxcd` itself is still
installed in both — the `flux` CLI is useful without those variables.

### Terraform and OpenTofu (tenv)

Both go through `pkgs.tenv` ([tofuutils/tenv](https://tofuutils.github.io/tenv))
in all three home configs rather than `pkgs.terraform` or `pkgs.opentofu`, so
per-repo `.terraform-version` and `.opentofu-version` pins are honoured. tenv
is the maintained successor to both tfenv and tofuenv; `tofuenv` is not in
nixpkgs at all.

**This replaced `pkgs.tfenv` on 19 Nov 2026.** A client pinned OpenTofu
**1.13.9** and nixpkgs 26.05 ships `opentofu` **1.11.14**, so `pkgs.opentofu`
could not satisfy the pin. Two routes were rejected before landing on tenv:

- **`pkgs.opentofu` alongside `tfenv`.** Those two genuinely *do* coexist
  (tenv-style collisions don't apply — opentofu ships only `tofu`, tfenv only
  `terraform`/`tfenv`), and it would have put `tofu` *inside* `flake.lock`.
  Killed purely by the version: 1.11.14 < 1.13.9.
- **`opentofu` from a second, unstable nixpkgs input.** Unstable has exactly
  1.13.9, so this would have worked *today* and stayed flake-locked. Rejected
  because it fixes one tofu version repo-wide: the next client bump, or a
  second repo on a different version, means editing the flake. That is the
  same trade already rejected for `pkgs.terraform`.

**Not both — now a three-way conflict.** `tenv` ships its own `bin/terraform`,
so `pkgs.tenv` + `pkgs.tfenv` and `pkgs.tenv` + `pkgs.terraform` both make the
home-manager profile fail to build outright (`two given paths contain a
conflicting subpath`). Verified empirically, not inferred. tenv claims **seven**
names, which is a wider land-grab than tfenv's two — check against it before
adding any of: `terraform`, `tofu`, `terragrunt`, `atmos`, `terramate`, `tf`,
`tenv`. Nothing in this repo currently collides, but `pkgs.terragrunt` and
`pkgs.atmos` would.

**No `TFENV_CONFIG_DIR` equivalent is needed, and that's not an oversight.**
tfenv derived `TFENV_ROOT` from its shim's location — a read-only store path
under nix — which is why that variable had to be set explicitly. tenv resolves
`TENV_ROOT` from `$HOME` (`~/.tenv`), so it never tries to write into
`/nix/store`. Setting `TENV_ROOT` here would be redundant.

`TENV_AUTO_INSTALL = "true"` *is* set, so a repo's pinned version is fetched on
first use instead of erroring. This is the same bargain already accepted for
kuberlr on `MacBookPro`: the first command in a new repo pauses to download. Drop
it if you'd rather `tenv tf install` / `tenv tofu install` explicitly — without
it, an unmet pin fails with a message naming the variable, so the failure is at
least self-describing.

**The shims exec `tenv` by name on `$PATH`**, not by absolute path. So `tofu`
and `terraform` die with `Failure during tofu call : exec: "tenv": executable
file not found in $PATH` if the nix profile isn't on `$PATH` — which reads like
a broken `tofu` install and isn't. Hit this while testing by invoking the store
path directly. Relevant to any wrapper or CI step that sanitises `$PATH`, and to
`sudo` without `--set-home`-style preservation.

**Cost, unchanged from tfenv:** the managed binaries are upstream downloads under
`~/.tenv`, outside the flake lock and not reproducible from it. Only `tenv`
itself (4.12.2) is pinned. `pkgs.cosign` is installed alongside to narrow that
exposure — it is tenv's preferred verifier for OpenTofu downloads (Sigstore
keyless); without it tenv prints `cosign executable not found, fallback to pgp
check` and takes the weaker path. Terraform downloads verify via HashiCorp PGP
either way, so cosign only helps the tofu side.

#### Migrating a machine off tfenv

`~/.tfenv` is now dead weight; tenv keeps its own versions in `~/.tenv` and
shares nothing with it. Per machine, after `darwin-rebuild switch`:

```bash
rm -rf ~/.tfenv           # was empty on the M3; check before assuming
tenv tofu install         # resolves .opentofu-version in the repo
tenv tf install           # resolves .terraform-version
```

Existing Terraform repos need no change: tenv reads `.terraform-version` and
`TFENV_TERRAFORM_VERSION`, so tfenv's per-repo pins carry over as-is. Confirm
with `tenv tofu list` / `tenv tf list` and `which -a terraform tofu` (both
should resolve into the nix profile, not `~/.tfenv/bin`).

### AI agents (`agentic-config`)

Every AI agent is configured by the external [`agentic-config`](https://github.com/andrewdavidbell/agentic-config)
flake, imported via `inputs.agentic-config.homeManagerModules.default`. Each
home config then declares only *which* agents that machine runs:

```nix
programs.agenticConfig = {
  skills.enable          = true;   # publish ~/.agents/skills/
  agents.claude.enable   = true;
  agents.opencode.enable = true;
  agents.kiro.enable     = true;   # MacBookPro only
};
```

**Division of responsibility.** `agentic-config` owns agent *configuration* —
MCP server lists, skills, subagents, slash commands, and baseline config files
(`~/.claude/*`, `~/.config/opencode/opencode.jsonc`, `~/.kiro/*`). This repo
owns agent *packages*: `pkgs.opencode` stays in `home.packages`, and Kiro is a
Homebrew cask in `darwinConfigurations/MacBookPro.nix`. Package pinning is a
machine concern, and home-manager cannot install casks at all.

Do **not** add `programs.claude-code` settings, opencode config, or Kiro config
here — change them in `agentic-config` and bump the flake input.

- **Guards.** Because packages live here and config lives upstream, the agent
  modules assert the binary is present. Enabling `agents.opencode.enable`
  without `pkgs.opencode` in `home.packages` fails the build with an explicit
  message rather than silently laying down dead config. **Kiro has no such
  guard** — it is a cask, invisible to home-manager at evaluation time, so
  enabling it on a machine without the cask fails silently.
- **`~/.claude/settings.json` is managed** (a read-only symlink into the store).
  In-app `/model` changes therefore don't persist across sessions — the model is
  pinned in `agentic-config`. Runtime state that *does* need to be writable is
  unaffected: permission approvals live in `~/.claude/settings.local.json`
  (git-ignored — see `programs.git.ignores` in `adbell.nix`) and app state in
  `~/.claude.json`. On first activation an existing writable `settings.json` is
  moved to `settings.json.backup` via `home-manager.backupFileExtension`.
- **Commands on `$PATH`:** `claude` (Anthropic). Additional providers are
  added in `agentic-config`, not here.
- **Shared MCP servers** ship in `agentic-config`'s `data/mcp-servers.nix` —
  currently `nixos`, `context7`, `aws-documentation`, `headroom`. All run as
  direct processes (npx/uvx/local CLI), so the list is portable across
  machines. Per-machine disable via `builtins.removeAttrs` when overriding
  `programs.agenticConfig.mcp.servers`. `headroom` additionally requires the
  CLI on `$PATH` — see `docs/headroom-setup.md` for the per-machine install.
- **Machine-local MCP servers** (HTTP transport, secrets, or client-
  specific like Claude Desktop) live in `docs/mcp-manual.md` with one-time
  recipes per host. Currently: Obsidian (for Claude Code + OpenCode) and
  eBay (for Claude Desktop).
- **Skills** (bespoke and third-party) — per-harness locations and the
  clone-and-symlink pattern for third-party skills live in
  `docs/skills.md`.
- **Kiro** (`agents.kiro.enable`, work machine only) reads the same
  `{ mcpServers = { … }; }` shape as Claude Code; bespoke skills are linked
  into `~/.kiro/skills/`. `~/.kiro/settings/mcp.json` is **seeded once and
  then left writable** — not a store symlink — so Kiro's MCP panel can
  toggle, add and delete servers normally. Nix writes an authoritative
  `~/.kiro/settings/mcp.json.nix-baseline` beside it (a path Kiro does not
  read) purely so the inevitable drift is diffable:
  `diff ~/.kiro/settings/mcp.json{,.nix-baseline}`. All four servers connect
  from a GUI-launched Kiro — despite it not inheriting an interactive shell,
  it resolves `uvx`/`npx`/`headroom` (verified 9 Sep 2026), so no absolute
  store paths are needed. A restart is required after the file first appears;
  reload-at-idle only covers edits to a file Kiro already tracks.

  **Do not restore the store symlink.** It was the original design, on the
  theory that a per-project `.kiro/settings/mcp.json` supplied the writable
  override slot. That is false in a **multi-root workspace**: with more than
  one repo open, Kiro does not honour the workspace-level file, so the
  read-only global was the only thing in play and all three panel operations
  failed with no override available. Changed 18 Nov 2026. Opt out entirely
  with `agents.kiro.seedMcp = false` if Kiro should own the file from scratch.

### Hermes (Nous Research desktop agent)

Hermes is installed as the `hermes-desktop` Homebrew cask on
`Andrews-MacBook-Pro-M3` only — exploratory tool on the personal
machine; any paid model backend (Nous Portal, direct provider API, or
local endpoint) is billed to a personal account, so it stays off the
work profile. The cask installs `Hermes.app` to `/Applications/`; the
`hermes` CLI appears on first-app-launch or via Hermes's own installer.

Everything under `~/.hermes/` (`config.yaml`, `.env`, `auth.json`,
`SOUL.md`, `skills/`, `memories/`, `sessions/`) is **not** nix-managed.
`hermes config set` and `hermes mcp add` both write to
`~/.hermes/config.yaml`, and Hermes's config has no `include` directive,
so the "managed base + writable overlay" pattern doesn't apply. Post-
install steps (Portal OAuth, MCP-server adds mirroring
`agentic-config/data/mcp-servers.nix`, symlinking shared skills) live
in `docs/hermes-setup.md`.

No `forHermes` module in `agentic-config` yet — revisit if Hermes
earns daily-driver status. See the "Deferred" section of that doc for
what a nix module would need to solve.

### AnythingLLM (local-first document chat)

AnythingLLM is the `anythingllm` Homebrew cask on **all three machines**.
There is no nixpkgs attribute at all (neither `anythingllm` nor
`anything-llm`), so unlike Obsidian this is not a choice between two
routes — the cask is the only one. The version floats outside
`flake.lock`.

**It does not belong in `agentic-config`, and not as a matter of taste:**
that is a home-manager flake, and home-manager cannot install casks at
all. Same split as Kiro — `agentic-config` owns agent *configuration*,
this repo owns agent *packages*.

The config is **not** nix-managed either, and the reason is worth
knowing because AnythingLLM *does* have a file-based MCP config at
`~/Library/Application Support/anythingllm-desktop/storage/plugins/anythingllm_mcp_servers.json`
(the same `{ "mcpServers": { … } }` shape as Claude Code and Kiro), so it
looks manageable. The app seeds that file itself on first boot and
rewrites it on add/delete, while provider keys, workspaces and chat
history sit in a SQLite DB and a `.env` beside it — one tree doing both
declared config and runtime state, with no `include` directive to
overlay into. Managing it would half-work: toggling a server does not
write the file, so a managed copy leaves toggle functional while
breaking add and delete.

No in-app-updater conflict to guard against today — the shipped
`app-update.yml` points electron-updater at the project template repo it
was scaffolded from, not AnythingLLM's releases, so no Obsidian-style
`updateDisabled` step is needed. Re-check it after a major version bump.

Storage layout, the `STORAGE_DIR` non-escape-hatch, first-launch
expectations, MCP wiring and uninstall live in
`docs/anythingllm-setup.md`.

### Tester Configuration

**The VM is an on-demand bootstrap rehearsal, not a mirror of production, and
not a sync target.** Demoted 31 Dec 2026. `homeConfigurations/tester.nix` still
broadly tracks `adbell.nix` — same git signing setup, identity externalised to
`~/.gitconfig.local`, same agent set (`claude`, `opencode`; Kiro is work-machine
only) — but it is expected to lag, and a green VM activation is **not** evidence
that a change is safe for production.

**Do not restore the mirror-and-sync arrangement without reading this.** It ran
from Feb to Dec 2026 and the history is unambiguous: of 59 commits touching
`Testers-Virtual-Machine.nix` / `tester.nix`, **54 were sync commits** carried
alongside a production change in the same commit. Of the 5 that touched the VM
alone, not one caught a production problem — `e5c1f49` was a rename, `6d21ebe`
and `cd854b7` *diverged* the VM from production, `1ff0a13` fixed a read-only
`lazy-lock.json` bug the VM had and production didn't, and `a86ed68` ("Sync
tester's `op://` refs with adbell") was the VM catching up. The VM never led.

Worse, it had already stopped testing the thing it was for: `tester.nix` did not
import `agentic-config` and rendered a static `opencode/opencode.jsonc` with no
MCP servers, so the MCP wiring went unexercised for months. That gap was closed
by a production commit (`408538d`), not by the VM noticing.

**Two divergences make "verifies production" false regardless.** Both are
documented elsewhere in this file, and both are load-bearing, not incidental:

- **`omlx` is excluded** from the VM (python@3.11 bottle vs Tahoe's libexpat), so
  it cannot reproduce the dependency-closure or `brew bundle` lock failures —
  precisely the ones that have halted real activations.
- **`cleanup = "uninstall"`** against production's `"none"`. This *masks* stale-
  root failures, so the VM is structurally blind to a class of fault that only
  exists on the production machines.

**What it is still good for, and it is the only thing that is:** proving the
declared config is *complete from zero*. `cleanup = "uninstall"` makes the VM
the one place the declared closure is shown to be **sufficient** rather than
merely present — production's `"none"` accumulates undeclared cruft by design
and can never demonstrate a from-scratch rebuild. Reach for the VM before
onboarding a new machine, or when a change touches first-activation behaviour
(`backupFileExtension` conflicts, a machine with no `~/.gitconfig.local`, no
`~/.config/zsh/local.zsh`, no `~/.aws/config`). Expect to spend the first step
syncing it up to production, because nothing keeps it current any more.

### Work Machine Configuration (`MacBookPro`)

`darwinConfigurations/MacBookPro` is the work machine (hostname `MacBookPro`). Its OS
user is `adbell` — the same login as the personal M3 — but it needs its own leaner home
config rather than reusing `adbell.nix`. Because the darwin ↔ home coupling normally
resolves the home config by `${username}` (which would collide on `adbell`), this darwin
config instead imports `inputs.self.homeConfigurations.MacBookPro.nixosModule` by explicit
flake attribute. `homeConfigurations.MacBookPro` still sets `home-manager.users.adbell`, so
the OS user is unchanged; only the flake attribute name differs. This is a deliberate
deviation from the by-`${username}` pattern — keep the comment in the file explaining it.

It shares the antidote/oh-my-posh Zsh setup and the neovim config with `adbell.nix`,
but runs a **lean work profile**:
- **Plain git:** no 1Password SSH commit signing and no `allowed_signers` (identity still
  comes from `~/.gitconfig.local`).
- **No 1Password:** the SSH agent socket, `op` CLI, biometric env, and the `1password`
  antidote plugin/cask are all dropped.
- **Dropped personal bits:** the personal `ob` (Obsidian vault) alias and the M3-only
  system packages (xld/utm/container). The `ic` (iCloud Drive) and `src` aliases, the
  `nvm` init, and the neovim `vm()` switcher are kept. (This list also carried FluxCD
  credential refs until 13 Nov 2026, when they were dropped from `adbell.nix` too.)
- **Homebrew** mirrors the M3's handling: the `jundot/omlx` tap plus `nvm`/`omlx` brews (neither
  is in nixpkgs) and `cleanup = "none"` for the same omlx dependency-closure reason.
- **Work-only cask:** `kiro` (AWS Kiro, the agentic IDE). It is backed by a work AWS
  account / Kiro subscription, so it stays off the personal M3 and the test VM.
- **Kiro-scoped prompt guard:** unlike `adbell.nix`, this config sets
  `programs.oh-my-posh.enableZshIntegration = false` and emits the
  `oh-my-posh init zsh` eval by hand in `programs.zsh.initContent`, wrapped in
  `if [[ "$TERM_PROGRAM" != "kiro" ]]`. oh-my-posh's `precmd` hook clobbers
  Kiro's terminal shell-integration markers, breaking output capture and exit
  codes for its agent. The prompt is unchanged in every other terminal, and only
  the prompt is suppressed — antidote, aliases and `$PATH` still load inside
  Kiro. See the Troubleshooting entry below.

### Standard Configurations

All configurations include:
- nix-homebrew integration for Homebrew management
- home-manager integration for user configuration
- Touch ID for sudo authentication
- 24-hour clock format
- Trackpad tap-to-click and three-finger drag enabled

## Adding New Configurations

### Adding a New Machine

1. Create a new file in `darwinConfigurations/` named after the machine (e.g., `New-Machine-Name.nix`)
2. Copy the structure from an existing darwin configuration
3. Customise the packages, Homebrew formulae/casks, and system settings
4. Add the configuration to `flake.nix`:
```nix
darwinConfigurations = {
  # ... existing configs
  New-Machine-Name = import ./darwinConfigurations/New-Machine-Name.nix
    (flakeContext // { username = "yourusername"; });
};
```

### Adding a New User

1. Create a new file in `homeConfigurations/` named after the user (e.g., `newuser.nix`)
2. Copy the structure from an existing home configuration
3. Customise the packages, programs, and user settings
4. Update user-specific values (email, username, etc.)
5. Add the configuration to `flake.nix`:
```nix
homeConfigurations = {
  # ... existing configs
  newuser = import ./homeConfigurations/newuser.nix
    (flakeContext // { username = "newuser"; homeDirectory = "/Users/newuser"; });
};
```

### Adding a New Darwin Module

1. Create a new file in `darwinModules/` with a descriptive name
2. Follow the module pattern shown in `nix-homebrew.nix`
3. Import the module in relevant darwin configurations:
```nix
imports = [
  # ... other imports
  (import ../darwinModules/your-module.nix flakeContext)
];
```

## Common Workflows

### Building and Activating Configurations

```bash
# Build darwin configuration (no root needed)
darwin-rebuild build --flake .#Andrews-MacBook-Pro-M3

# Activate darwin configuration (system-wide changes) — must run as root
sudo --set-home darwin-rebuild switch --flake .#Andrews-MacBook-Pro-M3
```

`darwin-rebuild switch` must be run as root. The `--set-home` flag sets `$HOME` to
root's home (`/var/root`) so the root-run activation doesn't leave root-owned files
(nix caches, state) in the invoking user's home directory; home-manager itself
resolves each user's home from `home.homeDirectory` in the config, not from `$HOME`,
so it targets the correct user with or without the flag. Home-manager is applied as
part of `darwin-rebuild` — the standalone `home-manager` CLI is not installed, so
there is no separate `home-manager switch`.

### Updating Dependencies

```bash
# Update all flake inputs
nix flake update

# Update specific input
nix flake lock --update-input nixpkgs
```

### Testing Changes

The test VM is **not** a pre-flight check for ordinary changes — it has never
caught one, and two structural divergences stop it from reproducing the failures
that actually halt activations (see **Tester Configuration** above). Build
locally instead; that catches evaluation errors, which is most of what a VM
activation would have caught:

```bash
darwin-rebuild build --flake .#Andrews-MacBook-Pro-M3
nix eval --json '.#darwinConfigurations.<host>.config.homebrew.casks'
```

Reach for the VM only for **from-zero** questions — a new-machine rehearsal, or a
change to first-activation behaviour. It will be behind production when you do;
sync it first.

```bash
# Build and activate on the test VM (home-manager is included via darwin-rebuild)
sudo --set-home darwin-rebuild switch --flake .#Testers-Virtual-Machine
```

## Patterns

Structural recipes for how config is arranged in this repo (as
opposed to how to debug it). See `docs/patterns.md`.

- **Managed base + writable local overlay** — pattern for tools where
  home-manager owns the shared baseline but you also need a writable
  local override slot (`~/.config/*` symlinks are read-only). Applied
  to opencode via `OPENCODE_CONFIG` pointing at
  `~/.config/opencode/local.jsonc`, activation-script-initialised to
  `{}` — both now owned by `agentic-config`'s opencode module, not this
  repo. Also natively used by Claude Code (`settings.json` managed,
  `settings.local.json` writable) and git identity (`~/.gitconfig.local`
  via `programs.git.includes`). Use this shape before adding a new
  tool's config to `xdg.configFile`.
- **Per-project override (agent harnesses)** — the fallback when a tool
  has no *global* writable slot. The project-scoped config outranks the
  managed global, costs no rebuild, and is scoped to one repo. Covers
  Kiro (`.kiro/settings/mcp.json`), opencode (`opencode.json`) and
  Claude Code (`.mcp.json` + `disabledMcpServers`), with a comparison
  table of merge granularity and disable syntax. General rule: the
  overlay pattern works wherever a tool separates declared config from
  runtime state, and fails wherever one file does both — which is why
  Claude Code's `/mcp` toggle survives being nix-managed.
  **Caveat (18 Nov 2026):** this pattern is *not* load-bearing for Kiro
  any more. Kiro ignores the workspace-level file in a multi-root
  workspace, so it could not serve as Kiro's override slot; Kiro's global
  `mcp.json` is seeded-and-writable instead. Treat per-project Kiro
  config as useful only in a single-root workspace.
- **Seed once, then hands off** — for a tool whose one config file holds
  both declared config and runtime state, and which offers no `include`
  directive to overlay into (so the writable-overlay pattern above
  cannot apply). Nix writes the baseline on first activation via
  `lib.hm.dag.entryAfter [ "linkGeneration" ]` and never touches it
  again, plus a read-only `*.nix-baseline` sibling as the drift oracle.
  Applied to Kiro's `~/.kiro/settings/mcp.json`. See `docs/patterns.md`.

## Agent onboarding

`docs/agent-harness-onboarding.md` — the task-shaped guide to adding or
disabling MCP servers and skills per harness, plus the checklist for
wiring up a new harness. Start there before `docs/skills.md` or
`docs/mcp-manual.md`, which are the reference material it points into.

## Troubleshooting

See `docs/troubleshooting.md` for the human-facing walkthroughs; the section below is the quick reference for Claude.

### `brew bundle` fails during `darwin-rebuild switch` → activation halts, symlinks don't flip

**Symptom:** The `darwin-rebuild switch` output finishes with something like:

```
Error: Cask '<name>' definition is invalid: undefined method '<x>' for Cask '<name>'
`brew bundle` failed! Failed to fetch <casks…>
```

Home-manager runs *after* the Homebrew bundle step in nix-darwin's activation, so a `brew bundle` failure aborts the whole activation before home-manager symlinks are updated. Repo edits in `homeConfigurations/`, `nvim/`, etc. therefore appear "not applied" even though the build succeeded.

**Diagnosis:** `undefined method '<x>' for Cask` means the upstream tap ships a cask that uses a Cask DSL feature newer than the installed Homebrew. The tap tracks HEAD and can pull ahead of shipped Homebrew releases.

**Fix (in order):**

1. `brew update && brew --version`. If a newer Homebrew has landed since the last attempt, retry `switch`.
2. Otherwise, comment out the offending cask in the affected `darwinConfigurations/<host>.nix`. Add a comment naming the failed method and the date, so future-you knows why it's disabled and when to try re-enabling.
3. Re-run `sudo --set-home darwin-rebuild switch --flake .#<host>`.
4. Verify a home-manager symlink flipped, e.g. `readlink ~/.config/nvim/lua` — the `/nix/store/<hash>-home-manager-files/...` prefix should differ from before.
5. Re-enable the cask once Homebrew ships a version that recognises the method (`brew info --cask <name>` should stop erroring).

**Cleanup-mode safety:** Dropping a cask from the declared list is safe on `Andrews-MacBook-Pro-M3.nix` and `MacBookPro.nix` (both `cleanup = "none"` — the installed app stays put). Do **not** use this workaround on `Testers-Virtual-Machine.nix` (`cleanup = "uninstall"` would remove the app on next activation).

### `brew bundle` fails with "circular dependency" → activation halts, symlinks don't flip

**Symptom:** `darwin-rebuild switch` finishes with:

```
Error: Formulae dependency graph sorting failed (likely due to a circular dependency):
<pair-A>: [... <pair-B> ...]
<pair-B>: [... <pair-A> ...]
```

Same downstream consequence as the cask DSL failure above — home-manager symlinks don't flip.

**Diagnosis:** Two installed formulae list each other in their local `INSTALL_RECEIPT.json` `runtime_dependencies`, usually after a `brew update` pulled one to a version whose dep list crosses over the other. On `cleanup = "none"` machines the cycle often persists because a **stale explicit install** — a formula removed from `brews = [...]` but never `brew uninstall`ed — keeps the cycled pair in the closure. `brew autoremove` will not clean stale roots whose receipts show `installed_on_request: true`.

Homebrew's own diagnostic commands (`brew uses`, `brew leaves`) currently 404 on macOS 26 Tahoe (`packages.dunno_tahoe.jws.json` doesn't exist yet), so fall back to parsing `/opt/homebrew/Cellar/*/*/INSTALL_RECEIPT.json` locally — full recipe in `docs/troubleshooting.md`.

**Fix (in order):**

1. Break the cycle exactly as Homebrew suggests: `brew update && brew uninstall --ignore-dependencies --force <pair-A> <pair-B> && brew install <pair-A> <pair-B>`.
2. If diagnosis found a stale root (declared nowhere in `brews`, `installed_on_request: true`): `brew uninstall <stale-root>` then `brew autoremove` to reap the subtree.
3. Retry `sudo --set-home darwin-rebuild switch --flake .#<host>` and verify a home-manager symlink flipped.

**Prevention:** on `cleanup = "none"` machines, when removing a brew from `brews = [...]`, `brew uninstall <name>` on that machine in the same commit — otherwise the formula and its dep closure survive indefinitely. The test VM's `cleanup = "uninstall"` masks this class of failure, so don't treat a green VM activation as a signal.

### `brew bundle` fails with "process has already locked" → activation halts

**Symptom:** `darwin-rebuild switch` dies at the Homebrew step with a lock
error naming **its own command line** — "A *<the very command you ran>*
process has already locked /opt/homebrew/Cellar/openssl@3". Same as the two
entries above — home-manager never runs, so repo edits look unapplied. Hit on
`Andrews-MacBook-Pro-M3` 18 Oct 2026, then `MacBookPro` 13 Nov 2026 — same
`openssl@3 3.6.5 -> 3.5.9` rollback, while the M3 was already settled. So it is
upstream churn each machine meets on its own next activation, not one machine's
local mess; fixing one does nothing for the others.

**Diagnosis:** there is no competing process; Homebrew deadlocked against
itself. A dependency landed in both the "upgrade outdated deps" and "install
deps" sets of one invocation. The cause was an upstream reshuffle pulled in by
the run's own auto-update — `openssl@3.6` was split out, so `openssl@3` rolled
*backwards* to 3.5.9 against 3.6.5 installed. The tell is a row in
`brew outdated --formula --verbose` where installed is **greater** than
available. The formula named in the error is rarely the culprit: `omlx` was
just the first thing `brew bundle` reached.

**Fix:** settle the closure one formula per `brew` process
(`brew upgrade openssl@3`, then each remaining dep, then the named package),
confirm `brew outdated` is empty, re-activate, and check `readlink ~/.zshrc`
flipped. Expect `already installed` for most — failed runs complete the
dependency phase before dying. Debris from aborted pours (a nested
`4.0.3/4.0.3` dir, an orphaned `*.tmp` keg) throws *different* errors on
retry; it's wreckage, not a new fault. `brew cleanup` won't remove a `.tmp`
keg — it has a valid receipt — so check for inbound symlinks and `rm -rf` it.

**Two red herrings in the 13 Nov output.** A tap-trust warning
("The following taps are not trusted: `anomalyco/tap`") prints mid-omlx-upgrade
and is unrelated — the omlx lines name `jundot/omlx`, declared `trusted = true`,
and `brew trust` fixes no deadlock. It *is* a separate real finding: that tap is
undeclared in this repo (`mutableTaps` defaults to `true`, `tap` lines are
additive, `cleanup = "none"`), so untap it or declare it. Also **do not answer
`y`** to `brew upgrade`'s "Would upgrade 11 dependencies… proceed?" prompt — one
process for all eleven is exactly the deadlock condition.

**Prevention:** run `brew update && brew outdated --formula --verbose` by hand
before a switch when Homebrew has churned, so a lock failure costs a brew run
rather than a halted activation — **per machine**. The test VM can't catch this
(it excludes `omlx`, and the trigger is upstream, not in the flake), and after
13 Nov neither can a green activation on the other production machine. A machine
already past it is a useful oracle for the target versions. Full entry in
`docs/troubleshooting.md`.

### `brew outdated --cask --greedy` output cannot be read at face value

**Symptom:** a cask audit shows apps months out of date — `brew outdated --cask`
empty, but `--greedy` listing `little-snitch (6.3.3) != 7.0`,
`claude (2.110.0…) != 20.10192.1…` and seven others, some gaps spanning major
versions.

**Neither reading is safe.** On the 31 Dec 2026 run the nine split three ways:
three current, two genuinely behind, four undeterminable. `brew outdated --cask`
compares the **Caskroom receipt**, not the installed bundle, and the receipt is
written only when *Homebrew* installs. Two separate things break it: (1)
`auto_updates` casks update themselves in place and never touch the receipt, so
it freezes while `/Applications` moves on — plain `brew outdated --cask`
excludes them for that reason and `--greedy` overrides the exclusion; (2)
**installer-style casks** (`zoom`, `synology-drive`, `anaconda`, `logi-options+`
ship `.pkg`/`.sh`/`(Installer)` artifacts — check `==> Artifacts` in
`brew info --cask`) have no bundle Homebrew tracks at all, so the receipt is all
it knows.

Verified: Little Snitch's bundle was **7.0** against a 6.3.3 receipt and Claude's
**20.10192.1** against 2.110.0 — both current, stale receipts, and Little Snitch
crossed a *major* version on its own. But **`comfy` was genuinely four minor
versions behind** (bundle 0.7.4 = receipt, available 1.4.0), and `zoom` had
self-updated to 7.2.5 yet still trailed 7.3.0.

**Verify, don't conclude:** `defaults read "/Applications/<App>.app/Contents/Info.plist" CFBundleShortVersionString`.
Bundle ≥ available → current, stale receipt. Bundle **equal to the receipt** and
behind available → the app has not self-updated; that one is real. Placeholder
(`0.0.1`) or installer cask → `Info.plist` can't answer, check in-app. Note the
artifact name in `brew info` often differs from the installed bundle
(`Comfy Desktop.app` vs the installed `ComfyUI.app`), so an unresolved row means
"look by hand", not "not installed".

**Do not set `greedy = true` to fix the reporting** — it works only by having
Homebrew overwrite a bundle the app also updates, the fight Obsidian's
`updateDisabled` prevents and the Discord section declines. Full entry, with a
sweep script, the three-way result table and an unexplained `vlc`
counter-example, in `docs/troubleshooting.md`.

### A newly-wired agent appears to ignore its MCP servers and skills

**Symptom:** agent wired, switch succeeded, files present and readable — agent
acts as though none of it exists. Hit with Kiro on `MacBookPro`, 9 Sep 2026;
both MCP and skills looked broken and neither was.

**Diagnose cheapest-first:** (1) fully restart the agent — config appearing
under a running instance differs from an edit it tracks; (2) check you're
looking in the right UI — Kiro lists skills under **Agent Steering & Skills**,
not an obvious place; (3) confirm activation ran at all
(`readlink ~/.claude/settings.json` — a `brew bundle` failure aborts activation
before home-manager links anything); (4) only then suspect the config.

**Do not assume symlink traversal.** Kiro reads skills through bare
`/nix/store` symlinks fine. That mechanism was diagnosed here and did **not**
apply; `recursive = true` is not needed anywhere. Full entry in
`docs/troubleshooting.md`.

### A nix-installed Python app can't see a `pip install`ed module

**Symptom:** a tool's docs say `pip install <module>`, you do, and nothing
changes. Hit with `ansible`/`netaddr` on the M3, 17 Oct 2026. The instinct is
to work out which `python3` is "the" one (macOS 3.9.6? Homebrew 3.11?) —
**that question is the trap**, and in that instance nothing was broken at all.

**Diagnosis:** nix Python applications are `buildPythonApplication`s whose
import path is hard-coded by `site.addsitedir()` in the real entrypoint, with
`PYTHONNOUSERSITE` exported. The interpreter is private and on nobody's
`$PATH`, so no `pip install` — `--user` or otherwise — can ever reach it.
Read the path instead of guessing:

```bash
head -3 "$(dirname "$(readlink -f "$(which ansible)")")/.ansible-wrapped"
```

Verify end-to-end through the tool, not with `python3 -c 'import x'`, which
tests the wrong interpreter and will mislead you.

**Fix:** usually none — the module is already propagated. If one genuinely is
missing, use `pkgs.ansible.overridePythonAttrs`; adding
`pkgs.python3Packages.<module>` to `home.packages` is inert. Full entry, plus
the `ansible-galaxy` precedence trap, in `docs/troubleshooting.md`.

### `kubectl` tab-completion does nothing

**Symptom:** `kubectl get po<TAB>` inserts a literal tab in a shell where
everything else completes. `kubectl` itself works.

**Diagnosis:** completion is not declared in this repo — the oh-my-zsh `kubectl`
plugin regenerates `$ZSH_CACHE_DIR/completions/_kubectl` in the background on
every shell start, discarding stderr and moving the file *regardless of exit
status*. A failed generator therefore caches an empty file silently. Most likely
on `MacBookPro`, where the generator runs through kuberlr and needs a reachable
API server (or a cached client in `~/.kuberlr/`) first.

**Fix:** `wc -l ~/.cache/zsh/completions/_kubectl` (healthy: ~200 lines) → run
`kubectl completion zsh | head -5` by hand to see the swallowed error →
authenticate if kuberlr has no client → `rm` the poisoned cache → open **two**
new shells (generation is async, so the cache is always one shell behind) →
verify with `zsh -i -c 'echo ${_comps[kubectl]:-NONE}'`.

**Do not** add `kubectl completion zsh` to `initContent` (synchronous,
cluster-dependent subprocess on every shell start) or add `pkgs.kubectl` for its
completions (shadowed on both machines). `kubectx`/`kubens` get theirs from
nixpkgs at build time and are unaffected; if *those* don't complete, the
generation was never activated. Full entry in `docs/troubleshooting.md`.

### Kiro's agent reports exit code -1 / captures the prompt as command output

**Applies to `MacBookPro` only.**

**Symptom:** Kiro's agent gets the oh-my-posh prompt box and the echoed input
line back as "command output", `exit code -1` instead of the real status, or
hangs in `Working...`. Typing commands by hand in the same terminal works fine.

**Diagnosis:** Kiro drives its terminal through VS Code-style shell integration,
which wraps each command in escape-sequence markers. oh-my-posh re-renders
`PROMPT` from a `precmd` hook on every draw and wipes those markers, so Kiro has
no command boundaries and nowhere to read the exit status from. Kiro's own docs
name oh-my-posh and Powerlevel10k as the culprits.

**Fix:** gate the prompt on `$TERM_PROGRAM` (Kiro sets `TERM_PROGRAM=kiro`) —
`programs.oh-my-posh.enableZshIntegration = false` plus a guarded
`eval "$(oh-my-posh init zsh …)"` in `programs.zsh.initContent`. Already wired in
`homeConfigurations/MacBookPro.nix`. Restart Kiro fully afterwards.

**Do not** fix this by hand-editing `~/.zshenv` / `~/.zshrc` or hijacking
`ZDOTDIR` — that is global (it strips the prompt from Terminal.app and from the
`darwin-rebuild` shell) and the next activation fights it. Full entry, including
how to undo that hack if an agent has already applied it, in
`docs/troubleshooting.md`.

### Claude Code fails with "SSL certificate verification failed" after a flake update

**Symptom:** every Claude Code session dies on the first request with
`API Error: Unable to connect to API: SSL certificate verification failed. Check
your proxy or corporate SSL certificates`. Hit on `Andrews-MacBook-Pro-M3`,
8 Nov 2026, right after `nix flake update` + switch; reverting `flake.lock`
appeared to fix it.

**The revert was not the fix, and believing it was freezes the lockfile
permanently.** The cause was never identified and the timing was coincidental.
This repo is ruled out on tested evidence, not inference:

- **Claude's CA roots are compiled into its Bun binary.** It connects fine with
  `NIX_SSL_CERT_FILE=/dev/null` *and* `SSL_CERT_FILE=/dev/null` — both are
  ignored. `NODE_EXTRA_CA_CERTS` is read but only *additive*. So **no nixpkgs
  `cacert`/`nss-cacert` change can ever cause this**, including the
  3.126 → 3.131.1 bump in that lockfile (it removed three eMudhra roots and
  nothing else; Anthropic chains to GTS Root R4, present in both).
- **The binaries were byte-identical** across the two generations (same
  SHA-256), same version 2.1.223, with identical `settings.json` and plugin dir.
- **Not store-path churn** (the plausible trigger for anything keying on
  executable path): `op` is also a nix binary, its path also changed, and it
  made successful TLS calls during the failure window. Little Snitch holds no
  rules referencing any `/nix/store` path, and as a connection firewall it
  cannot fail a certificate anyway.

**Do not revert `flake.lock` for this.** Diagnose *while it fails* —
`echo | openssl s_client -connect api.anthropic.com:443 -servername api.anthropic.com`
should show `GTS WE1` → `GTS Root R4` and `Verify return code: 0`; any other
issuer names the interceptor. Note a failed request records model `<synthetic>`
in `~/.claude/projects/*/*.jsonl` (transcript timestamps are UTC).

Also remember `darwin-rebuild switch` runs `brew bundle` with
`onActivation.upgrade = true`, so an activation changes things **outside** the
nix store that a lockfile revert does not undo. Full entry, including the
reusable generation-forensics recipe for any "the flake update broke X" claim,
in `docs/troubleshooting.md`.

### Neovim warns that a `vim.lsp.*` function is deprecated

**Symptom:** `nvim` *occasionally* prints e.g.
`vim.lsp.buf_get_clients() is deprecated. Run ":checkhealth vim.deprecated" for more information`.
Hit on `MacBookPro`, 13 Nov 2026 — but `nvim/lua` renders from this repo into
all three configs, so it is never machine-specific. "Occasionally" is the clue,
not a complication: `vim.deprecate` warns once per session and the call site ran
on LSP attach, so it fires on the first buffer with a language server and then
goes quiet.

**Diagnosis: grep the plugin directory, not this repo.** Neovim plugins here are
lazy.nvim's, not nix's. This repo manages no `lazy-lock.json`, but lazy.nvim
writes one at `~/.config/nvim/lazy-lock.json` and it is authoritative — so
plugin versions are pinned **per machine by an unmanaged file, outside
`flake.lock`**.

```bash
grep -rn "buf_get_clients" ~/.local/share/nvim*/lazy/ | grep -v '/doc/'
```

That found `project.nvim` (`ahmedkhalf`, abandoned at its Apr 2023 commit —
check the *branch* HEAD, as the API's `pushed_at` counts other branches). The
runtime shim's third argument is a **deadline**: `vim.deprecate(old, new,
'0.12')` at `$VIMRUNTIME/lua/vim/lsp.lua:1542` names the removal version, which
0.12.4 is already past, so the next minor makes it a nil-call error.

**Fix:** moved to the maintained fork `DrKJeff16/project.nvim` with
`main = "project"` (it renames the module `project_nvim` → `project`), then
**`:Lazy update project.nvim` per machine** and restart.

**The spec change alone is not enough, and `rm -rf` of the checkout does not
help** — `lazy-lock.json` pins the commit. lazy.nvim re-points `origin` but
checks out the locked commit, and since the fork shares ahmedkhalf's history
that commit resolves against the new remote with no error, leaving the fork's
remote at pre-fork code: `lua/project_nvim/` present, `lua/project/` absent,
so `config` fails with `module 'project' not found`. Any spec change that must
land as new code needs `:Lazy update`.

**Do not** adopt `coffebar/project.nvim`, the commonly-suggested fork: stale
since Sep 2023 and carrying the identical bug. Verify a fork fixed the actual
line (`curl` + `grep` against raw.githubusercontent.com) before switching.
Sweep the whole plugin set with `nvim -c 'checkhealth vim.deprecated'`, ideally
at nvim minor bumps. Full entry in `docs/troubleshooting.md`.

### showkeys crashes with "Invalid 'win': Expected Lua number"

**Symptom:** `vim.schedule callback: …/lazy/showkeys/lua/showkeys/utils.lua:58:
Invalid 'win': Expected Lua number`, under `nvim_win_set_config`. Hit on
`MacBookPro`, 13 Nov 2026, at the same time as the project.nvim failure above —
**the two are unrelated**, and nothing in this repo appears in the stack.

**Diagnosis: current, not stale — so `:Lazy update` cannot fix it.** The
installed copy is byte-identical to `nvzone/showkeys` main (`cb0a502`, May
2025). `clear_and_close` (`utils.lua:81`) calls `redraw()` →
`nvim_win_set_config(state.win, …)` *before* checking `state.win`, and the
timer callback is `schedule_wrap`'d — so `timer:stop()` cannot cancel one
already queued, and any path that nils `state.win` first makes the queued call
pass nil. `config/lazy.lua`'s startup `ShowkeysToggle` is why this repo sees it.

**Fix:** `nvim/lua/plugins/showkeys.lua` wraps `clear_and_close` with the guard
upstream already uses in `parse_key()`. Wrap the **module table field** (
`init.lua` resolves it per keypress, so a captured local would be bypassed),
and remember that adding `config` makes `setup()` yours to call — lazy.nvim
only invokes it implicitly for `opts` *without* `config`.

**Always ask "stale or broken?" before `:Lazy update`** — compare local HEAD to
upstream's default branch. The two cases need opposite fixes and this repo has
one of each. Don't patch `~/.local/share/nvim/lazy/` directly; it is reverted
by the next update and invisible to the other machines. Full entry in
`docs/troubleshooting.md`.

## Important Constraints

- **Architecture:** All configurations target `aarch64-darwin` (Apple Silicon Macs)
- **Git signing:** Configured to use 1Password SSH signing for git commits. The signer binary is `op-ssh-sign` from the **1Password Homebrew cask** at `/Applications/1Password.app` — 1Password is kept as a cask rather than nixpkgs because its integrity check requires running from `/Applications` proper (the `op` CLI stays in Nix via `pkgs._1password-cli`). `programs.git.signing.key` is `null`, so the signing key is supplied via `~/.gitconfig.local` (below).
- **Git identity:** Name, email, and signing key are intentionally absent from the repo. They live in `~/.gitconfig.local` on the machine, included via `programs.git.includes`. Create this file on any new machine:
  ```ini
  [user]
      name = Your Name
      email = you@example.com
      signingkey = ssh-ed25519 AAAA...
  ```
- **Git signature verification:** `gpg.ssh.allowedSignersFile` points at `~/.config/git/allowed_signers` (path declared in the repo; content is machine-local identity, like `~/.gitconfig.local`). Create this file on any new machine so `git log --show-signature` can verify commits:
  ```text
  you@example.com namespaces="git" ssh-ed25519 AAAA...
  ```
- **Editor:** Neovim is set as the default editor
- **Shell:** Zsh with oh-my-posh and antidote plugin manager. The theme is a
  **vendored** copy of powerlevel10k_rainbow at `oh-my-posh/`, not `useTheme` —
  see Shell Environment above before changing it, and note `MacBookPro.nix`
  writes the theme path by hand.

## Modification Guidelines

When modifying this repository:

1. **Maintain consistency:** Keep the functional pattern and structure across all configuration files
2. **Test first:** Use test configurations for experimental changes
3. **Update both:** When changing system packages, consider if user packages also need updating
4. **Document changes:** Update this file if you add new patterns or conventions
5. **Preserve integration:** Maintain the darwin ↔ home-manager integration pattern
6. **Keep organised:** Put shared configuration in modules, machine-specific config in darwinConfigurations, user-specific config in homeConfigurations
7. **No mandatory darwin sync.** There is no sync target: each darwin config is edited on its own merits. `Andrews-MacBook-Pro-M3.nix` is the personal machine, `MacBookPro.nix` the deliberately leaner work profile, and `Testers-Virtual-Machine.nix` an on-demand bootstrap rehearsal that is expected to lag (see **Tester Configuration**). Apply a shared change to another machine when it fits that machine, not out of obligation — and still document intentional differences with comments. This replaced a rule requiring every production change to be mirrored into the test VM; that cost a second edit per change, created a silent-drift trap that fired at least once, and returned nothing over ~10.5 months.

## Technologies Used

- **Nix flakes:** Reproducible configuration management
- **nix-darwin:** macOS system-level configuration
- **home-manager:** User-level dotfiles and configuration
- **nix-homebrew:** Declarative Homebrew package management
- **nixpkgs 26.05:** Stable package versions from Nix package collection (darwin channel)
