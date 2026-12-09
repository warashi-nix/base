# コンテナ内の ~/ghq 配下には chelly-handoff の clone 単体だけを mount する。
# ~/ghq の親を mount すると、コンテナ内で ghq get した clone が handoff の管理外のまま
# 専用領域に残る。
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
      コンテナ内の ~/ghq 配下に見せる chelly-handoff の clone。
      キーは ~/ghq からの path、値は handoff の ID。clone は専用領域の `<キー>/<ID>` にある。
    '';
  };

  options.warashi.chelly.handoffSessionRepo = mkOption {
    type = types.nullOr types.str;
    default = null;
    description = ''
      `chelly --handoff NAME run` を cwd に関わらず起動する clone の、handoffRepos のキー。
    '';
  };

  config.warashi.chelly = mkIf (config.warashi.brainium.repository != null) {
    handoffRepos.${config.warashi.brainium.repository} = "brainium";
    handoffSessionRepo = config.warashi.brainium.repository;
  };
}
