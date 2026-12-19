# pi は chelly のコンテナの中でだけ動かすので、host には入れず、配る設定の bundle だけを作る。
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.pi;
  instructions = pkgs.writeText "pi-AGENTS.md" config.warashi.agent-instructions.text;
  # output-style に当たる仕組みが無いので、最上位の指示は system prompt への追記で渡す。
  appendSystem = pkgs.writeText "pi-APPEND_SYSTEM.md" (
    "# Output Style: grilling\n\n" + config.warashi.agent-instructions.grillingBody
  );
  bundle = pkgs.runCommand "pi-config-bundle" { } ''
    mkdir -p "$out"
    cp ${instructions} "$out/AGENTS.md"
    cp ${appendSystem} "$out/APPEND_SYSTEM.md"
  '';
in
{
  options.warashi.pi = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable warashi pi coding agent configurations.";
    };
    bundle = mkOption {
      type = types.package;
      readOnly = true;
      description = ''
        pi の agent directory (~/.pi/agent) に写す AGENTS.md と APPEND_SYSTEM.md を束ねた store path。
        認証状態や履歴は含まない。
      '';
    };
  };

  config.warashi.pi = { inherit bundle; };
}
