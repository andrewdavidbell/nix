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
      # Kiro is the `kiro` cask in darwinConfigurations/MacBookPro.nix. It is
      # AWS-account-backed, so it stays off the personal M3 and the test VM.
      # Note agentic-config cannot assert the cask is present -- enabling this
      # without the cask just lays down config nothing reads.
      programs.agenticConfig.agents.kiro.enable = true;
      home = {
        username = lib.mkForce username;
        homeDirectory = lib.mkForce homeDirectory;
        packages = [
          pkgs.awscli2
          # tenv's preferred verifier for OpenTofu downloads (Sigstore
          # keyless). Without it tenv prints "cosign executable not found" and
          # falls back to the PGP check — still verified, but the weaker path,
          # and these binaries arrive from outside flake.lock.
          pkgs.cosign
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
          pkgs.opencode
          pkgs.ruff
          pkgs.shellcheck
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
          # Provides the `huggingface-cli` and `hf` binaries (Hugging Face CLI).
          pkgs.python313Packages.huggingface-hub
        ];
        stateVersion = "26.05";
        sessionPath = [
          "${homeDirectory}/.local/bin"
          "${homeDirectory}/.rd/bin"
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
          # Emit as a `Host *` block, rendered after the includes so host-specific
          # settings in config.d/* win (SSH uses the first value seen per option).
          settings."*" = {
            # ServerAliveCountMax defaults to 3 so disconnect will occur after 3 minutes
            ServerAliveInterval = 60;
          };
        };
        git = {
          enable = true;
          # Identity is machine-local via ~/.gitconfig.local, which may fan
          # out to further per-directory includes (see git-config(1)
          # `includeIf`).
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
            # Load-bearing here: identity is routed by remote URL via
            # ~/.gitconfig.local, so `git init` with no remote yet resolves
            # no `[user]` block and would otherwise silently misattribute.
            user.useConfigOnly = true;
            # Verify SSH-signed commits; file content is machine-local,
            # like ~/.gitconfig.local. Matches the pattern in adbell.nix.
            gpg.ssh.allowedSignersFile = "~/.config/git/allowed_signers";
          };
          ignores = [
            ".DS_Store"
            ".vscode"
          ];
          includes = [
            { path = "~/.gitconfig.local"; }
          ];
        };
        go = {
          enable = true;
          # Matches adbell.nix — see the rationale there. Replaces the former
          # GOROOT/GOPATH entries in home.sessionVariables: GOROOT pointed at
          # ${pkgs.go}/libexec, which nixpkgs does not create (the real root is
          # ${pkgs.go}/share/go), and GOPATH pointed at ~/Source/go, a third
          # location that matched neither machine. Set via programs.go.env so
          # it lands in Go's own env file rather than the shell environment.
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
          # The zsh integration is hand-rolled in programs.zsh.initContent below
          # so it can be gated on $TERM_PROGRAM. Kiro's terminal shell
          # integration breaks when a precmd prompt engine re-renders PROMPT, so
          # the theme path travels with that eval rather than living in
          # useTheme/configFile here. See docs/troubleshooting.md.
          #
          # Consequence worth knowing: because the path is written out by hand
          # down there, this machine does NOT pick up a theme change made via
          # the option. Both places move together or the prompt silently
          # diverges from the other two machines.
          enableZshIntegration = false;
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
            src = "cd ~/Documents/Local\\ Source";
            dps = "docker ps | grep -v \"k8s_\"";
          };
          initContent = lib.mkMerge [
            (lib.mkBefore ''
              # Set up ZSH cache directory for oh-my-zsh plugins
              export ZSH_CACHE_DIR="$HOME/.cache/zsh"
              [[ -d "$ZSH_CACHE_DIR/completions" ]] || mkdir -p "$ZSH_CACHE_DIR/completions"
            '')
            ''
              # Kiro (TERM_PROGRAM=kiro) drives its integrated terminal through
              # shell integration; a prompt engine that rewrites PROMPT on every
              # precmd wipes the command-boundary markers, so the agent reads the
              # prompt as command output and gets exit code -1. Everywhere else,
              # keep the rainbow prompt. See docs/troubleshooting.md.
              if [[ "$TERM_PROGRAM" != "kiro" ]]; then
                eval "$(${pkgs.oh-my-posh}/bin/oh-my-posh init zsh \
                  --config ${../oh-my-posh/powerlevel10k_rainbow.omp.json})"
              fi

              export NVM_DIR="$HOME/.nvm"
              [[ -e "''${HOMEBREW_PREFIX}/opt/nvm/nvm.sh" ]] && source "''${HOMEBREW_PREFIX}/opt/nvm/nvm.sh"

              vm() {
                select config in kickstart lazyvim nvchad
                do NVIM_APPNAME=nvim-$config nvim $@; break; done
              }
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
            #                world-readable /nix/store path.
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
