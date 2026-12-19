{
  lib,
  writeShellApplication,
  podman,
  volumes ? [ ],
}:
writeShellApplication {
  name = "chelly-vm-reclaim";
  runtimeInputs = [ podman ];
  text = ''
    volumes=(${lib.escapeShellArgs volumes})
  ''
  + builtins.readFile ./reclaim.sh;
}
