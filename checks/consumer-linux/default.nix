{
  networking.hostName = "consumer-linux";
  warashi.sops.enable = false;
  users.allowNoPasswordLogin = true;
  boot.loader.grub.enable = false;
  fileSystems."/" = {
    device = "none";
    fsType = "tmpfs";
  };
}
