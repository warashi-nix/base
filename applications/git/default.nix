{ lib, ... }:
{
  options.warashi.git.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi git configurations.";
  };

  imports = (
    builtins.map (module: ./. + "/${module}") (
      builtins.filter (x: x != "default.nix" && x != "checks.nix" && lib.strings.hasSuffix ".nix" x) (
        builtins.attrNames (builtins.readDir ./.)
      )
    )
  );
}
