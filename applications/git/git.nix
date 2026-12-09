{
  pkgs,
  config,
  lib,
  ...
}:
let
  cfg = config.warashi.git;
in
{
  options.warashi.git.allowedSigners = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "SSH public keys trusted to sign commits as user.email.";
  };

  config = lib.mkIf cfg.enable {
    programs.git = {
      enable = true;
      package =
        if pkgs.stdenv.hostPlatform.isDarwin then
          pkgs.git.override { osxkeychainSupport = false; }
        else
          pkgs.git;
      includes = [
        { path = "~/.config/git/local"; }
      ];
      settings = {
        user = {
          name = "Shinnosuke Sawada-Dazai";
          email = "3600530+Warashi@users.noreply.github.com";
        };
        alias = {
          sw = "switch";
          sc = "switch -c";
          sch = ''! git fetch origin HEAD && git switch -c "$1" FETCH_HEAD; :'';
          delete-merged = "!git branch --merged | cut -c3- | xargs git branch -d";
          copr = "! gh pr list | fzf --tmux --accept-nth=1 | xargs --no-run-if-empty gh pr checkout --detach";
        };
        core = {
          precomposeunicode = true;
          untrackedCache = true;
          fsmonitor = false; # fsmonitor は IPC を使うので、coding agent の sandbox では動かない
        };
        push.default = "simple";
        commit = {
          verbose = true;
        };
        pull.ff = "only";
        init.defaultBranch = "main";
        fetch.prune = true;
        diff = {
          colorMoved = "default";
        };
        gpg.ssh = {
          defaultKeyCommand = "ssh-add -L";
        }
        // lib.optionalAttrs (cfg.allowedSigners != [ ]) {
          allowedSignersFile = toString (
            pkgs.writeText "allowed_signers" (
              lib.concatMapStrings (key: "${config.programs.git.settings.user.email} ${key}\n") cfg.allowedSigners
            )
          );
        };
      };
      ignores = [
        (builtins.readFile ./ignore)
      ];
      lfs = {
        enable = true;
      };
      signing = {
        format = "ssh";
        signByDefault = true;
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
        signer = "/Applications/1Password.app/Contents/MacOS/op-ssh-sign";
      };
    };
  };
}
