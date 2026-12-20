{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.taskweb;
  tools = inputs.brainium-tools.packages.${pkgs.stdenv.hostPlatform.system};
  owner = config.warashi.username;
  home = config.home-manager.users.${owner}.warashi;
  identity = config.home-manager.users.${owner}.programs.git.settings.user;
  id = 400;
  # clone は chelly VM の volume にあり host からは見えないので、service は guest で動かす。
  # 祖先の home は本人だけが辿れるので、clone だけを別の場所に見せる
  clone = "/run/taskweb-clone";
  # 専用ユーザーの所有で書くと agent がそのファイルを書けず、agent が作るファイルには group でも
  # ACL でも専用ユーザーが追記できない。idmap で clone の中だけ、本人の所有として読み書きする
  mountClone = pkgs.writeShellScript "taskweb-mount-clone" ''
    exec ${pkgs.util-linux}/bin/mount --bind \
      -o 'X-mount.idmap=u:${toString config.warashi.chelly-vm.ownerUid}:${toString id}:1 g:${toString config.ids.gids.users}:${toString id}:1' \
      ${escapeShellArg cfg.source} ${clone}
  '';
  # guest の / は tmpfs なので、tailnet のノードの鍵は volume に置いて再起動をまたぐ
  state = "/home/.taskweb";
in
{
  options.warashi.taskweb = {
    enable = mkEnableOption "chelly VM の中で chelly handoff の brainium の clone を専用ユーザーで読み書きし、tailnet の中だけに出す taskweb";
    hostname = mkOption {
      type = types.str;
      default = "taskweb";
      description = "tailnet でのホスト名。";
    };
    source = mkOption {
      type = types.str;
      default = "/home/${owner}/.local/share/containers/storage/volumes/${home.chelly.settings.handoff_volume}/_data/${home.brainium.repository}/${
        home.chelly.handoffRepos.${home.brainium.repository}
      }";
      defaultText = literalExpression ''"<podman の volume handoff_volume>/${repository}/${handoff ID}"'';
      description = "読み書きする chelly handoff の clone の、guest での path。";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.warashi.chelly-vm.enable;
        message = "taskweb reads the brainium clone in the chelly VM; enable warashi.chelly-vm";
      }
    ];

    microvm.vms.chelly.config = {
      # guest の / は tmpfs で毎回作り直すので、volume の state の所有者とずれないよう id を固定する
      users.users.taskweb = {
        isSystemUser = true;
        uid = id;
        group = "taskweb";
      };
      users.groups.taskweb.gid = id;
      # 初回の Tailscale の認証 URL は journal にしか出ず、guest の本人は sudo できない
      users.users.${owner}.extraGroups = [ "systemd-journal" ];
      systemd.tmpfiles.rules = [
        "d ${state} 0700 taskweb taskweb - -"
        "d /var/lib/taskweb 0700 taskweb taskweb - -"
        "d ${clone} 0755 root root - -"
      ];

      systemd.services.taskweb = {
        description = "brainium の task を tailnet に出す taskweb";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        # tasklog が git でコミットする
        path = [ pkgs.git ];
        environment = {
          GIT_AUTHOR_NAME = identity.name;
          GIT_AUTHOR_EMAIL = identity.email;
          GIT_COMMITTER_NAME = identity.name;
          GIT_COMMITTER_EMAIL = identity.email;
        };
        serviceConfig = {
          # BindPaths は idmap できないので、service の namespace の外で mount する。
          # clone が無い間(chelly handoff remove の後)は失敗し、再起動に任せる
          ExecStartPre = "+${mountClone}";
          ExecStart = "${getExe tools.taskweb-tailnet} -C ${clone} -hostname ${cfg.hostname} -state-dir /var/lib/taskweb -tasklog ${tools.brainium-tools}/bin/tasklog";
          ExecStopPost = "+-${pkgs.util-linux}/bin/umount ${clone}";
          User = "taskweb";
          BindPaths = [ "${state}:/var/lib/taskweb" ];
          # tmpfs は BindPaths で /home の中の state だけを見せ、残りの home を隠す
          ProtectHome = "tmpfs";
          Restart = "on-failure";
          RestartSec = "30s";
        };
      };

      # mount は消された clone を掴み続けるので、作り直されたら mount し直す
      systemd.paths.taskweb-source = {
        wantedBy = [ "paths.target" ];
        pathConfig = {
          PathChanged = dirOf cfg.source;
          Unit = "taskweb-rebind.service";
        };
      };
      systemd.services.taskweb-rebind = {
        description = "作り直された brainium の clone を taskweb に mount し直す";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.systemd}/bin/systemctl try-restart taskweb.service";
        };
      };
    };
  };
}
