{
  imports = (
    builtins.map (module: ./. + "/${module}") (
      builtins.filter (x: x != "default.nix" && x != "checks.nix") (
        builtins.attrNames (builtins.readDir ./.)
      )
    )
  );
}
