# Codex CLI は chelly のコンテナの中でだけ動かすので、host には入れず、配る設定の bundle だけを作る。
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  instructions = pkgs.writeText "codex-AGENTS.md" config.warashi.agent-instructions.text;
  settings = (pkgs.formats.toml { }).generate "codex-config.toml" {
    # コンテナと egress の制限を境界にする。Codex の sandbox (bwrap) は chelly のコンテナの中では
    # 起動できず、自動審査 (approvals_reviewer) は sandbox の外に出る操作しか審査しない。
    approval_policy = "never";
    sandbox_mode = "danger-full-access";
    # 版は image の作り直しで上げる。
    check_for_update_on_startup = false;
    # developer_instructions は subagent にも渡るので、最上位だけの指示だと本文で断る。
    developer_instructions = ''
      # Output Style: grilling

      この節は最上位の agent (`/root`) だけに適用する。subagent は従わず、渡された依頼をそのまま進める。

    ''
    + config.warashi.agent-instructions.grillingBody;
  };
  bundle = pkgs.runCommand "codex-config-bundle" { } ''
    mkdir -p "$out"
    cp ${instructions} "$out/AGENTS.md"
    cp ${settings} "$out/config.toml"
  '';
in
{
  options.warashi.codex = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable warashi Codex CLI configurations.";
    };
    bundle = mkOption {
      type = types.package;
      readOnly = true;
      description = ''
        Codex に配る AGENTS.md と config.toml を束ねた store path。認証状態や履歴は含まない。
      '';
    };
  };

  config.warashi.codex = { inherit bundle; };
}
