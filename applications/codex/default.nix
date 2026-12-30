# Codex CLI は chelly のコンテナの中でだけ動かすので、host には入れず、配る設定の bundle だけを作る。
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.codex;
  instructions = pkgs.writeText "codex-AGENTS.md" config.warashi.agent-instructions.text;
  settings = (pkgs.formats.toml { }).generate "codex-config.toml" {
    # コンテナと egress の制限を境界にする。Codex の sandbox (bwrap) は chelly のコンテナの中では
    # 起動できず、自動審査 (approvals_reviewer) は sandbox の外に出る操作しか審査しない。
    approval_policy = "never";
    sandbox_mode = "danger-full-access";
    # 版は image の作り直しで上げる。
    check_for_update_on_startup = false;
  };
  bundle = pkgs.runCommand "codex-config-bundle" { } ''
    mkdir -p "$out/etc/skills"
    cp ${instructions} "$out/AGENTS.md"
    cp ${settings} "$out/etc/config.toml"
    ${concatStringsSep "\n" (
      mapAttrsToList (name: path: ''cp -r ${path} "$out/etc/skills/${name}"'') cfg.skills
    )}
  '';
in
{
  options.warashi.codex = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable warashi Codex CLI configurations.";
    };
    skills = mkOption {
      type = types.attrsOf types.path;
      default = { };
      description = "/etc/codex/skills 以下に配置する skill。名前がディレクトリ名になる。";
    };
    bundle = mkOption {
      type = types.package;
      readOnly = true;
      description = ''
        Codex に配る AGENTS.md と、/etc/codex に見せる etc を束ねた store path。認証状態や履歴は含まない。
      '';
    };
  };

  config.warashi.codex = { inherit bundle; };
}
