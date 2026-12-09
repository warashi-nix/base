# 完全な host config は無関係なパッケージまで辿り、Darwin 向けの IFD を要求して aarch64-linux では
# 失敗するため、chelly の home-manager モジュールだけを取り込む。
{ homeManagerLib, chellyModuleInputs }:
let
  # sops-nix 本体の home-manager モジュールは鍵ソースの assertion を要求するため、
  # cfg.envfiles が参照する sops.secrets.*.path だけをスタブで満たす。
  sopsSecretsStub =
    { lib, ... }:
    {
      options.sops.secrets = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, ... }:
            {
              options.path = lib.mkOption {
                type = lib.types.str;
                default = "/run/secrets/${name}";
              };
            }
          )
        );
        default = { };
      };
    };

  agentBundle = { pkgs, ... }: { warashi.chelly.claudeBundle = pkgs.emptyDirectory; };
in
{
  pkgs,
  hostHomeModule,
  extraModules ? [ ],
}:
(homeManagerLib.homeManagerConfiguration {
  inherit pkgs;
  extraSpecialArgs = {
    inputs = chellyModuleInputs;
  };
  modules = [
    sopsSecretsStub
    agentBundle
    ./default.nix
    hostHomeModule
    {
      home = {
        username = "warashi";
        homeDirectory = if pkgs.stdenv.hostPlatform.isDarwin then "/Users/warashi" else "/home/warashi";
        stateVersion = "24.11";
      };
    }
  ]
  ++ extraModules;
}).config
