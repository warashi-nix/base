{ config, lib, ... }:
with lib;
{
  options.warashi.chelly.handoffRepos = mkOption {
    type = types.attrsOf (types.strMatching "[A-Za-z0-9][A-Za-z0-9._-]*");
    default = { };
    example = {
      "github.com/acme/pkm" = "main";
    };
    description = ''
      どの chelly run でもコンテナ内の ~/ghq 配下に見せる chelly handoff の clone (handoff_always)。
      キーは ~/ghq からの path、値は handoff の ID。
    '';
  };

  options.warashi.chelly.handoffSessionRepo = mkOption {
    type = types.nullOr types.str;
    default = null;
    description = ''
      chelly run が作業を始める clone の、handoffRepos のキー。
    '';
  };
}
