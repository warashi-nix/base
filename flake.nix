{
  inputs = {
    # keep-sorted start block=yes
    agent-skills = {
      url = "github:Kyure-A/agent-skills-nix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
      };
    };
    chelly = {
      url = "github:Warashi/chelly";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
      };
    };
    darwin = {
      url = "github:nix-darwin/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    devshell = {
      url = "github:numtide/devshell";
      inputs = {
        nixpkgs.follows = "nixpkgs";
      };
    };
    direnv-instant = {
      url = "github:Mic92/direnv-instant";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
      };
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    emacs-spectreshell = {
      url = "github:Warashi/emacs-spectreshell";
      inputs = {
        nixpkgs.follows = "nixpkgs";
      };
    };
    emacs-twist = {
      url = "github:Warashi/twist.nix";
    };
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
    };
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs = {
        flake-compat.follows = "";
        nixpkgs.follows = "nixpkgs";
      };
    };
    git-wit = {
      url = "github:Warashi/git-wit";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
      };
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    locdog = {
      url = "github:Warashi/locdog";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    my-emacs = {
      url = "path:./applications/emacs/twist";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        org-babel.follows = "org-babel";
        sekken.follows = "sekken";
        twist.follows = "emacs-twist";
        emacs-spectreshell.follows = "emacs-spectreshell";
      };
    };
    my-emacs-pkgs = {
      url = "path:./applications/emacs/twist/lock";
    };
    nix-mac-app-identity = {
      url = "github:natsukium/nix-mac-app-identity";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixpkgs = {
      url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    };
    org-babel = {
      url = "github:emacs-twist/org-babel";
    };
    rex = {
      # stable はまだリリースがなく、snapshot は不安定なので preview を追う
      url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sekken = {
      url = "github:Warashi/sekken";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # keep-sorted end
  };

  nixConfig = {
    extra-substituters = [
      "https://nix-community.cachix.org"
      "https://fenix.cachix.org"
      "https://warashi.cachix.org"
    ];

    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "fenix.cachix.org-1:ecJhr+RdYEdcVgUkjruiYhjbBloIEGov7bos90cZi0Q="
      "warashi.cachix.org-1:rtCm332XStmyk6/izNzI4hvpj5+14lMCIFbwEAgwAyw="
    ];
  };

  outputs =
    { self, flake-parts, ... }@inputs:
    flake-parts.lib.mkFlake { inherit inputs; } (
      { flake-parts-lib, ... }@topLevel:
      let
        inherit (flake-parts-lib) importApply;
        flakeModules.default = importApply ./flake-module.nix { localFlake = self; };
      in
      {
        systems = [
          "x86_64-linux"
          "aarch64-linux"
          "aarch64-darwin"
        ];

        imports = [
          # keep-sorted start
          flakeModules.default
          inputs.devshell.flakeModule
          inputs.git-hooks.flakeModule
          inputs.treefmt-nix.flakeModule
          # keep-sorted end
        ];

        flake = {
          inherit flakeModules;
        };

        hosts.consumer-darwin = {
          system = "aarch64-darwin";
          modules = [ ./checks/consumer-darwin ];
        };

        hosts.consumer-linux = {
          system = "x86_64-linux";
          modules = [ ./checks/consumer-linux ];
        };

        perSystem =
          {
            lib,
            system,
            inputs',
            config,
            pkgs,
            ...
          }:
          let
            homeTestArgs = {
              homeManagerLib = inputs.home-manager.lib;
              inherit inputs;
              darwinPkgs = self.darwinConfigurations.consumer-darwin.pkgs;
              linuxPkgs = self.nixosConfigurations.consumer-linux.pkgs;
            };
            chellyTestArgs = removeAttrs homeTestArgs [ "inputs" ] // {
              chellyModuleInputs = inputs;
            };
          in
          {
            checks = inputs'.my-emacs.checks // {
              devShell = config.devShells.default;
              option-naming = pkgs.callPackage ./checks/option-naming.nix {
                systems = [
                  self.darwinConfigurations.consumer-darwin
                  self.nixosConfigurations.consumer-linux
                ];
              };
              locdog-config = pkgs.callPackage ./applications/locdog/config-test.nix homeTestArgs;
              brainium-handoff-config = pkgs.callPackage ./applications/brainium-handoff/config-test.nix homeTestArgs;
              chelly-config = pkgs.callPackage ./applications/chelly/config-test.nix chellyTestArgs;
              chelly-go-proxy-config = pkgs.callPackage ./applications/chelly/go-proxy-config-test.nix chellyTestArgs;
              chelly-egress-log-config = pkgs.callPackage ./applications/chelly/egress-log-config-test.nix (
                removeAttrs chellyTestArgs [ "linuxPkgs" ]
              );
              git-check-new-ignored = pkgs.callPackage ./applications/git/handoff/package.nix { };
              brainium-handoff-pending = pkgs.callPackage ./applications/brainium-handoff/package.nix { };
              require-signed-push = pkgs.callPackage ./applications/git/signed-push/package.nix { };
              slack-notify = pkgs.callPackage ./applications/slack-notify/package.nix { };
              claude-extra-settings = pkgs.callPackage ./applications/claude/extra-settings-test.nix { };
              chelly-session-messaging = pkgs.callPackage ./applications/chelly/session-messaging-test.nix { };
              chelly-build-hooks = pkgs.callPackage ./applications/chelly/build-hooks-test.nix { };
              chelly-go-proxy = pkgs.callPackage ./applications/chelly/go-proxy/package.nix { };
              chelly-egress = pkgs.callPackage ./applications/chelly/egress/package.nix {
                spec = "/dev/null";
              };
              chelly-gvproxy-egress-log = pkgs.callPackage ./applications/chelly/egress-log/package.nix {
                logPath = "/tmp/chelly-egress.log";
              };
              chelly-handoff-session = pkgs.callPackage ./applications/chelly/handoff-session/package.nix {
                next = "/bin/false";
                workspaces = "/srv/chelly-workspaces";
                sessionDirectory = "/srv/chelly-workspaces/github.com/example/repo/repo";
              };
              chelly-prepare = pkgs.callPackage ./applications/chelly/prepare/package.nix {
                stateDirectory = "/tmp/chelly-prepare";
                workspaces = "/srv/chelly-workspaces";
                next = "/bin/false";
              };
              chelly-profile = pkgs.callPackage ./applications/chelly/profile/package.nix {
                profiles.web = [
                  "/tmp/managed-settings.json:/etc/claude-code/managed-settings.json:ro"
                ];
                next = "/bin/false";
              };
            };
            apps = inputs'.my-emacs.packages.default.makeApps {
              lockDirName = "applications/emacs/twist/lock";
            };
            pre-commit = {
              check.enable = true;
              settings = {
                src = ./.;
                hooks = {
                  actionlint.enable = true;
                  # hadolint.enable = true; # https://github.com/NixOS/nixpkgs/issues/594855
                  treefmt.enable = true;
                };
              };
            };

            treefmt = {
              projectRootFile = "flake.nix";
              programs = {
                # keep-sorted start block=yes
                gofmt = {
                  enable = true;
                };
                keep-sorted = {
                  enable = true;
                };
                nixfmt = {
                  enable = true;
                };
                pinact = {
                  enable = true;
                  update = false;
                  # sandbox 内ではネットワークに出られず GitHub API での検証が必ず失敗するため
                  verify = false;
                  settings = {
                    version = 3;
                    # v17 のような major のみのタグはフルバージョン解決に GitHub API が必要になるため
                    ignore_actions = [
                      {
                        name = "cachix/cachix-action";
                        ref = ".*";
                      }
                    ];
                  };
                };
                shfmt = {
                  enable = true;
                };
                # keep-sorted end
              };
              settings = {
                formatter = {
                  # keep-sorted start block=yes
                  nixfmt = {
                    excludes = [
                      "**/_sources/generated.nix"
                    ];
                  };
                  tombi = {
                    command = pkgs.lib.getExe pkgs.tombi;
                    # sandbox 内では schemastore のカタログを取得できないため --offline を付ける
                    options = [
                      "format"
                      "--offline"
                    ];
                    includes = [ "*.toml" ];
                  };
                  # keep-sorted end
                };
              };
            };

            devshells.default = {
              devshell = {
                packages =
                  with pkgs;
                  [
                    # keep-sorted start
                    age
                    git
                    just
                    nix-output-monitor
                    nvfetcher
                    sops
                    ssh-to-age
                    # keep-sorted end
                  ]
                  ++ config.pre-commit.settings.enabledPackages;
                startup = {
                  pre-commit = {
                    text = config.pre-commit.shellHook;
                  };
                };
              };
            };
          };
      }
    );
}
