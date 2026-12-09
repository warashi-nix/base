args:
builtins.foldl' (checks: name: checks // import (./. + "/${name}/checks.nix") args) { } (
  builtins.filter (name: builtins.pathExists (./. + "/${name}/checks.nix")) (
    builtins.attrNames (builtins.readDir ./.)
  )
)
