# iGPU を guest に渡す。APU の VBIOS は PCI の ROM ではなく ACPI の VFCT にあり、guest の amdgpu は
# それを見られないので、host で VFCT から取り出して QEMU の romfile で渡す。
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.warashi.chelly-vm;
  owner = config.warashi.username;
  address = cfg.amdgpu.pciAddress;
  rom = "/run/chelly-vm-vbios/vbios.rom";
in
{
  options.warashi.chelly-vm.amdgpu.pciAddress = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "0000:65:00.0";
    description = "PCI address of the AMD GPU handed to the guest. The host stops using it.";
  };

  config = lib.mkIf (cfg.enable && address != null) {
    # microvm.nix が起動時に vfio-pci へ付け替えるが、host の amdgpu が掴んだ後の unbind は避ける。
    # initrd で読み込むホストは、その一覧からも外す。
    boot.blacklistedKernelModules = [ "amdgpu" ];

    systemd.services.chelly-vm-vbios = {
      description = "chelly VM に渡す iGPU の VBIOS を取り出す";
      before = [ "microvm@chelly.service" ];
      requiredBy = [ "microvm@chelly.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        RuntimeDirectory = "chelly-vm-vbios";
        RuntimeDirectoryMode = "0755";
        UMask = "0022";
        ExecStart = lib.escapeShellArgs [
          "${pkgs.callPackage ./package.nix { }}/bin/chelly-vm-extract-vbios"
          "/sys/firmware/acpi/tables/VFCT"
          "/sys/bus/pci/devices/${address}"
          rom
        ];
      };
    };

    home-manager.users.${owner}.warashi.chelly.runtime_options.podman.run = [
      "--device=/dev/dri"
      "--device=/dev/kfd"
      # guest の render・video の group を rootless のコンテナに持ち込む。
      # "--group-add=keep-groups"
    ];

    microvm.vms.chelly.config =
      { pkgs, ... }:
      {
        microvm.devices = [
          {
            bus = "pci";
            path = address;
            qemu.deviceExtraArgs = "romfile=${rom}";
          }
        ];
        # linux-firmware 全体は guest の store disk を数百 MB 太らせるので、amdgpu の分だけ入れる。
        hardware.firmware = [
          (pkgs.runCommand "amdgpu-firmware" { } ''
            mkdir -p $out/lib/firmware
            cp -r ${pkgs.linux-firmware}/lib/firmware/amdgpu $out/lib/firmware/
          '')
        ];
        users.users.${owner}.extraGroups = [
          "render"
          "video"
        ];
      };
  };
}
