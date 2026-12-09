{ lib, ... }:
{
  options.warashi.brainium.repository = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "github.com/example/notes";
    description = "Path of the brainium clone relative to ~/ghq.";
  };
}
