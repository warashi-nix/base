# 中身の無い sops ファイルで評価とビルドを通すため、検証は切る。
{ config, ... }:
{
  networking.hostName = "consumer-darwin";
  warashi.sops.defaultSopsFile = ./secrets.yaml;
  sops.validateSopsFiles = false;
  home-manager.users.${config.warashi.username}.sops.validateSopsFiles = false;
}
