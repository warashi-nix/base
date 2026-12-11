{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
{
  imports = [ inputs.rex.homeManagerModules.default ];

  options.warashi.rex.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi Rex configurations.";
  };

  config = lib.mkIf config.warashi.rex.enable {
    home.packages = [ (pkgs.callPackage ./promptpane.nix { }) ];
    programs.rex = {
      enable = true;
      config = ./init.lua;
      # Mac の rex は Rex.app が持つ。
      package = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin null;
      # ~/.ssh/config は home-manager で管理していないので、guard は必要なら `rex terminfo setup` で入れる。
      sshGuard = false;
    };
  };
}
