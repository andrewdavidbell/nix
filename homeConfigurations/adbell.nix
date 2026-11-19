{ inputs, username, homeDirectory, ... }@flakeContext:
let
  homeModule = { config, lib, pkgs, ... }: {
    imports = [
      # Neutral entrypoint: pulls in the shared MCP + skills modules and every
      # agent module. Nothing is wired until an agent is enabled below.
      inputs.agentic-config.homeManagerModules.default
    ];
    config = {
      programs.agenticConfig.skills.enable = true;
      # Agent config (MCP servers, skills, subagents, baseline files) is owned
      # by the agentic-config flake; this repo only declares which agents the
      # machine runs. Agent *packages* stay in home.packages below.
      programs.agenticConfig.agents.claude.enable = true;
      programs.agenticConfig.agents.opencode.enable = true;
      home = {
        username = lib.mkForce username;
        homeDirectory = lib.mkForce homeDirectory;
        packages = [
          # The full ansible bundle (13.7.0), not just ansible-core — so
          # community.general, ansible.posix and ansible.utils are already
          # present, as is the netaddr that ansible.utils' ipaddr/ipwrap
          # filters need. Do NOT `ansible-galaxy collection install`: galaxy
          # copies in ~/.ansible/collections shadow these and sit outside
          # flake.lock. See docs/troubleshooting.md.
          pkgs.ansible
          pkgs.awscli2
          # tenv's preferred verifier for OpenTofu downloads (Sigstore
          # keyless). Without it tenv prints "cosign executable not found" and
          # falls back to the PGP check — still verified, but the weaker path,
          # and these binaries arrive from outside flake.lock.
          pkgs.cosign
          pkgs.discord
          pkgs.ffmpeg
          pkgs.fluxcd
          pkgs.gh
          # gcloud, plus the GKE auth plugin. Extra components must come from
          # this wrapper, never `gcloud components install`: the SDK is a
          # read-only store path, so gcloud's own component manager cannot
          # write to it. Same reason `gcloud components update` fails — the
          # version is whatever nixpkgs pins, bumped via `nix flake update`.
          # The plugin is the credential helper kubectl execs for GKE clusters;
          # it must exist as its own binary on $PATH, which is exactly what the
          # wrapper puts in the profile's bin.
          (pkgs.google-cloud-sdk.withExtraComponents [
            pkgs.google-cloud-sdk.components.gke-gcloud-auth-plugin
          ])
          pkgs.jq
          pkgs.k3d
          pkgs.k9s
          # Ships both `kubectx` (switch cluster context) and `kubens`
          # (switch default namespace). Interactive fuzzy selection needs
          # fzf on $PATH, which programs.fzf below provides.
          pkgs.kubectx
          # Helm. The attribute is kubernetes-helm; `pkgs.helm` is an
          # unrelated Haskell package, and the binary this installs is
          # plain `helm`.
          pkgs.kubernetes-helm
          pkgs.llmfit
          pkgs.mas
          pkgs.opencode
          pkgs.pwgen
          # Terraform *and* OpenTofu version manager (tofuutils/tenv), the
          # maintained successor to tfenv and tofuenv. Replaced pkgs.tfenv on
          # 19 Nov 2026 when a client pinned OpenTofu 1.13.9 — nixpkgs 26.05
          # ships opentofu 1.11.14, so pkgs.opentofu cannot satisfy that pin.
          #
          # Deliberately *not* alongside pkgs.tfenv or pkgs.terraform: tenv
          # ships its own bin/terraform, so they collide on that path and
          # buildEnv refuses to build the profile ("two given paths contain a
          # conflicting subpath"). tenv claims terraform, tofu, terragrunt,
          # atmos, terramate and tf.
          #
          # Versions come from `tenv tf|tofu install` and per-repo
          # .terraform-version / .opentofu-version files; it also reads tfenv's
          # TFENV_TERRAFORM_VERSION, so existing Terraform repos are unchanged.
          # Consequence, unchanged from tfenv: the binaries are upstream
          # downloads under ~/.tenv, outside nix and not reproducible from the
          # flake lock. Migration steps in AGENTS.md.
          pkgs.tenv
          # Required by nvim-treesitter's `main` branch, which compiles parsers
          # at install time via the tree-sitter CLI (unlike `master`, which
          # shipped precompiled .so files).
          pkgs.tree-sitter
          pkgs._1password-cli
        ];
        stateVersion = "26.05";
        sessionPath = [
          "${homeDirectory}/.local/bin"
        ];
        sessionVariables = {
          HOMEBREW_NO_ANALYTICS = 1;
          EDITOR = "nvim";
          # tenv needs no TFENV_CONFIG_DIR equivalent: it resolves TENV_ROOT
          # from $HOME (~/.tenv), not from its own shim's location, so unlike
          # tfenv it never tries to write versions into /nix/store.
          #
          # Auto-install so a repo's pinned version is fetched on first use
          # instead of erroring. Same bargain already accepted for kuberlr on
          # MacBookPro: the first command in a new repo pauses to download.
          TENV_AUTO_INSTALL = "true";
        };
      };
      xdg.configFile = {
        "nvim/init.lua".source = ../nvim/init.lua;
        "nvim/.editorconfig".source = ../nvim/.editorconfig;
        # lazy-lock.json not managed here — lazy.nvim creates it directly
        # (home-manager symlinks are read-only, but lazy needs to write updates)
        "nvim/lua".source = ../nvim/lua;
        "nvim-kickstart/init.lua".source = ../nvim-kickstart/init.lua;
        "nvim-kickstart/lua".source = ../nvim-kickstart/lua;
        "nvim-lazynvim/init.lua".source = ../nvim-lazynvim/init.lua;
        "nvim-lazynvim/lua".source = ../nvim-lazynvim/lua;
        "nvim-nvchad/init.lua".source = ../nvim-nvchad/init.lua;
        "nvim-nvchad/lua".source = ../nvim-nvchad/lua;
        # Exam-matched bash shell for CKA/CKAD/CKS drills; launched by kdrill()
        # in programs.zsh.initContent below. See AGENTS.md → Exam drill shell.
        "bash/k8s-drill.bashrc".source = ../bash/k8s-drill.bashrc;
      };
      programs = {
        fzf = {
          enable = true;
        };
        ssh = {
          enable = true;
          enableDefaultConfig = false;
          includes = [
            "config.d/*"
          ];
          # Emit these as a `Host *` block (settings."*"), which home-manager
          # renders *after* the includes. SSH uses the first value seen for each
          # option, so host-specific settings in `config.d/*` must come first and
          # win. `extraOptionOverrides` would emit them at the top of the file,
          # ahead of the Include, pre-empting config.d (e.g. GitHub auth).
          # settings uses freeform upstream directive names (capitalised).
          settings."*" = {
            IdentityAgent = "\"~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock\"";
            # ServerAliveCountMax defaults to 3 so disconnect will occur after 3 minutes
            ServerAliveInterval = 60;
          };
        };
        git = {
          enable = true;
          settings = {
            core = {
              pager = "less -r";
            };
            pull = {
              rebase = true;
            };
            fetch = {
              prune = true;
            };
            diff = {
              colorMoved = "zebra";
            };
            rebase = {
              autoStash = true;
              autoSquash = true;
            };
            init = {
              defaultBranch = "main";
            };
            # Refuse to commit when no identity is configured, instead of
            # falling back to git's auto-derived `$USER@$(hostname).local`.
            # No-op here (~/.gitconfig.local always sets `[user]` on this
            # machine) but load-bearing on the work box, where identity is
            # routed by remote URL and a repo with no remote yet has none.
            user.useConfigOnly = true;
            # Verify SSH-signed commits against this file (committer email ->
            # allowed public key). The path is shared; the file content is
            # machine-local identity, created per machine like ~/.gitconfig.local
            # (see CLAUDE.md).
            gpg.ssh.allowedSignersFile = "~/.config/git/allowed_signers";
          };
          ignores = [
            ".DS_Store"
            ".vscode"
            "**/.claude/settings.local.json"
          ];
          includes = [
            { path = "~/.gitconfig.local"; }
          ];
          signing = {
            format = "ssh";
            key = null;
            signByDefault = true;
            # 1Password is a Homebrew cask (it must live in /Applications
            # proper for its integrity check), so op-ssh-sign is at the stable
            # /Applications path, not a nix-store path.
            signer = "/Applications/1Password.app/Contents/MacOS/op-ssh-sign";
          };
        };
        go = {
          enable = true;
          # Go's default GOPATH is ~/go, which parks a module cache and a bin
          # dir at the top level of $HOME. Redirect onto XDG paths to match the
          # rest of the CLI tooling (nvim, gh, uv already use ~/.cache and
          # ~/.local/share). home-manager renders this to
          # ~/Library/Application Support/go/env on darwin — which is exactly
          # where Go reads GOENV from, so it applies to every invocation
          # regardless of shell.
          #
          # GOBIN must be listed explicitly: it defaults to $GOPATH/bin, which
          # is not on PATH. ~/.local/bin is (see home.sessionPath above), so
          # `go install` output is actually runnable.
          #
          # GOCACHE likewise: Go resolves it via os.UserCacheDir(), which on
          # darwin returns ~/Library/Caches and ignores XDG_CACHE_HOME, so
          # leaving it unset would strand the build cache outside ~/.cache.
          #
          # GOROOT is deliberately absent — the toolchain derives it from the
          # store path of its own binary. Setting it by hand goes stale on
          # every nixpkgs bump.
          env = {
            GOPATH = "${homeDirectory}/.local/share/go";
            GOBIN = "${homeDirectory}/.local/bin";
            GOMODCACHE = "${homeDirectory}/.cache/go/mod";
            GOCACHE = "${homeDirectory}/.cache/go/build";
          };
        };
        neovim = {
          defaultEditor = true;
          enable = true;
          viAlias = true;
          vimAlias = true;
        };
        oh-my-posh = {
          enable = true;
          enableZshIntegration = true;
          # Vendored theme rather than `useTheme`. Upstream
          # powerlevel10k_rainbow ships no kubectl segment, and a theme from
          # the package is a read-only store path, so it cannot be extended in
          # place. `settings`, `useTheme` and `configFile` are mutually
          # exclusive (home-manager asserts on more than one), so gaining one
          # segment means owning the whole file. Copied verbatim from
          # oh-my-posh 29.14.0 with a single kubectl segment inserted after
          # `aws` — diff it against
          # ${pkgs.oh-my-posh}/share/oh-my-posh/themes/ after a version bump
          # and only that insertion should show.
          configFile = ../oh-my-posh/powerlevel10k_rainbow.omp.json;
        };
        ripgrep = {
          enable = true;
        };
        uv = {
          enable = true;
        };
        zsh = {
          enable = true;
          shellAliases = {
            ic = "cd ~/Library/Mobile\\ Documents/com~apple~CloudDocs";
            ob = "cd ~/Library/Mobile\\ Documents/iCloud~md~obsidian/Documents";
            src = "cd ~/Documents/Local\\ Source";
          };
          initContent = lib.mkMerge [
            (lib.mkBefore ''
              # Set up ZSH cache directory for oh-my-zsh plugins
              export ZSH_CACHE_DIR="$HOME/.cache/zsh"
              [[ -d "$ZSH_CACHE_DIR/completions" ]] || mkdir -p "$ZSH_CACHE_DIR/completions"
            '')
            ''
              # 1Password SSH agent
              export SSH_AUTH_SOCK=~/Library/Group\ Containers/2BUA8C4S2C.com.1password/t/agent.sock
              export OP_BIOMETRIC_UNLOCK_ENABLED=true

              # k3s cluster token (1Password reference), for the k3s-ansible
              # playbooks in the turingpi repo. This is a *reference*, not
              # the secret, so it is safe in a public repo —
              # but it only resolves under `op run`/`op inject`. A bare
              # `ansible-playbook` gets the literal "op://..." string.
              export K3S_TOKEN="op://Homelab/k3s-token/password"

              export NVM_DIR="$HOME/.nvm"
              [[ -e "''${HOMEBREW_PREFIX}/opt/nvm/nvm.sh" ]] && source "''${HOMEBREW_PREFIX}/opt/nvm/nvm.sh"

              vm() {
                select config in kickstart lazyvim nvchad
                do NVIM_APPNAME=nvim-$config nvim $@; break; done
              }

              genpass() {
                if [[ -z "$1" || ! "$1" =~ ^[0-9]+$ ]]; then
                  echo "Usage: genpass <length>"
                  return 1
                fi
                pwgen -Bsy "$1" 1 | pbcopy
                echo "Password copied to clipboard"
              }

              # Drop into the k8s exam drill shell: bash (what the exam gives
              # you) with a lab-only KUBECONFIG, `k`, and the do/now shortcuts.
              # Config in ../bash/k8s-drill.bashrc; rationale in AGENTS.md.
              #
              # pkgs.bashInteractive rather than `bash` off $PATH: /bin/bash on
              # macOS is 3.2.57 (2007) and predates what `kubectl completion
              # bash` needs, and naming the store path pins the drill shell to
              # the locked version instead of whatever activation last put on
              # $PATH.
              kdrill() {
                ${pkgs.bashInteractive}/bin/bash \
                  --rcfile ~/.config/bash/k8s-drill.bashrc -i
              }

              [[ -e ~/.config/op/plugins.sh ]] && source ~/.config/op/plugins.sh
            ''
            # Machine-local overlay — the writable half of the "managed base +
            # writable local overlay" pattern (docs/patterns.md), applied to the
            # shell. Sourced last so it can override anything nix or antidote
            # set up. Both files are optional, so this is a no-op on a machine
            # that has neither.
            #
            #   local.zsh    on-the-fly tweaks: aliases, functions, PATH bits.
            #                Either get promoted into this file later, or stay
            #                machine-specific forever.
            #   secrets.zsh  tokens and API keys (chmod 600). Never in this
            #                repo — it's public — and never in
            #                home.sessionVariables, which renders into a
            #                world-readable /nix/store path. Prefer an
            #                `op://` reference (as K3S_TOKEN above) where the
            #                consumer can resolve one; secrets.zsh is for the
            #                tokens that must be a literal value in the
            #                environment.
            #
            # `if` rather than `[[ … ]] && source`, so a missing file doesn't
            # leave $? nonzero for the first prompt to render as an error.
            (lib.mkAfter ''
              if [[ -f "$HOME/.config/zsh/local.zsh" ]]; then
                source "$HOME/.config/zsh/local.zsh"
              fi
              if [[ -f "$HOME/.config/zsh/secrets.zsh" ]]; then
                source "$HOME/.config/zsh/secrets.zsh"
              fi
            '')
          ];
          antidote = {
            enable = true;
            plugins = [
              # Oh My Zsh
              "getantidote/use-omz"
              "ohmyzsh/ohmyzsh path:lib"
              # Plugins
              "ohmyzsh/ohmyzsh path:plugins/1password"
              "ohmyzsh/ohmyzsh path:plugins/git"
              "ohmyzsh/ohmyzsh path:plugins/docker"
              "ohmyzsh/ohmyzsh path:plugins/docker-compose"
              "ohmyzsh/ohmyzsh path:plugins/kubectl"
              "ohmyzsh/ohmyzsh path:plugins/aws"
              "ohmyzsh/ohmyzsh path:plugins/gcloud"
              "ohmyzsh/ohmyzsh path:plugins/npm"
              "ohmyzsh/ohmyzsh path:plugins/python"
              "ohmyzsh/ohmyzsh path:plugins/uv"
              # Completions
              "zsh-users/zsh-completions kind:fpath path:src"
              # Fish-like features
              "zdharma-continuum/fast-syntax-highlighting kind:defer"
              "zsh-users/zsh-autosuggestions"
              "zsh-users/zsh-history-substring-search"
            ];
            useFriendlyNames = true;
          };
        };
      };
    };
  };
  nixosModule = { ... }: {
    home-manager.users.${username} = homeModule;
  };
in
(
  (
    inputs.home-manager.lib.homeManagerConfiguration {
      modules = [
        homeModule
      ];
      pkgs = import inputs.nixpkgs {
        system = "aarch64-darwin";
        config = { allowUnfree = true; };
      };
    }
  ) // { inherit nixosModule; }
)
