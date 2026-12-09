{
  inputs,
  config,
  pkgs,
  lib,
  ...
}:
let
  sources = pkgs.callPackage ./_sources/generated.nix { };
  vimConfig = pkgs.callPackage ./config.nix { };
  vim' = pkgs.vim.overrideAttrs {
    inherit (sources.vim) src;
    version = "dev-${sources.vim.date}-${lib.substring 0 8 sources.vim.version}";
  };
in
{
  options.warashi.vim.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi vim configurations.";
  };

  config = lib.mkIf config.warashi.vim.enable {
    home.packages = [
      vim'
    ];
    xdg = {
      configFile = {
        "vim" = {
          source = vimConfig;
          recursive = true;
        };
      };
    };
  };
}
