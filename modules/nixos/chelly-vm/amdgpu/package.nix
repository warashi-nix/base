{ writers }:
writers.writePython3Bin "chelly-vm-extract-vbios" { } (builtins.readFile ./extract-vbios.py)
