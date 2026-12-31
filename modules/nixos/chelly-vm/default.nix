{
  config,
  inputs,
  lib,
  ...
}:
let
  cfg = config.warashi.chelly-vm;
  owner = config.warashi.username;
  tap = "vm-chelly";
  hostAddress = "10.231.0.1";
  guestAddress = "10.231.0.2";
  prefixLength = 30;
  dataDir = "${config.users.users.${owner}.home}/.local/share/chelly";
in
{
  imports = [
    inputs.microvm.nixosModules.host
    ./reclaim
  ];

  options.warashi.chelly-vm = {
    enable = lib.mkEnableOption "chelly agent VM";
    ownerUid = lib.mkOption {
      type = lib.types.int;
      description = "uid of the primary user on the host. virtiofs shows host uids as is.";
    };
    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "SSH public keys the host's podman remote client uses to reach the guest.";
    };
    mem = lib.mkOption {
      type = lib.types.int;
      description = "Guest memory in MiB.";
    };
    vcpu = lib.mkOption {
      type = lib.types.int;
      description = "Guest vCPUs.";
    };
    diskSize = lib.mkOption {
      type = lib.types.int;
      description = "Size in MiB of the guest volume holding podman storage and named volumes.";
    };
    uplink = lib.mkOption {
      type = lib.types.str;
      description = "Host interface the guest's traffic is masqueraded to.";
    };
  };

  config = lib.mkMerge [
    # host module は既定で有効なので、VM を宣言しないホストでは切る。
    { microvm.host.enable = cfg.enable; }
    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = cfg.authorizedKeys != [ ];
          message = "chelly-vm needs a key for the podman remote client";
        }
      ];

      home-manager.users.${owner}.warashi.chelly.remote.uri =
        "ssh://${owner}@${guestAddress}/run/user/${toString cfg.ownerUid}/podman/podman.sock";

      systemd.network.networks."40-chelly-vm" = {
        matchConfig.Name = tap;
        address = [ "${hostAddress}/${toString prefixLength}" ];
      };
      networking.nat = {
        enable = true;
        internalInterfaces = [ tap ];
        externalInterface = cfg.uplink;
      };
      services.resolved.settings.Resolve.DNSStubListenerExtra = hostAddress;
      networking.firewall.interfaces.${tap} = {
        allowedUDPPorts = [ 53 ];
        allowedTCPPorts = [ 53 ];
      };
      # firewall の全 interface 共通の許可(sshd など)は tap にも効くので、別の table で先に
      # 落とす。nftables は table ごとに判定し、どれかの drop で止まる。宛先を書き換えた通信
      # (記録の DNS の redirect など)は書き換えた側が許すものとして通す。
      networking.nftables.tables.chelly-vm-isolation = {
        family = "inet";
        content = ''
          chain input {
            type filter hook input priority filter - 1; policy accept;
            iifname "${tap}" ct state established,related return
            iifname "${tap}" meta l4proto { tcp, udp } th dport 53 return
            iifname "${tap}" ct status dnat return
            iifname "${tap}" counter drop
          }

          chain forward {
            type filter hook forward priority filter - 1; policy accept;
            iifname "${tap}" ip daddr { 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16 } counter drop
            iifname "${tap}" ip6 daddr { fc00::/7, fe80::/10 } counter drop
          }
        '';
      };

      microvm.vms.chelly.config = {
        system.stateVersion = config.system.stateVersion;

        microvm = {
          inherit (cfg) mem vcpu;
          # 使っていない分を host に返す。各コンテナの --memory の合計は mem を超えてよい。
          balloon = true;
          interfaces = [
            {
              type = "tap";
              id = tap;
              mac = "02:00:00:c4:e1:01";
              tap.vhost = true;
            }
          ];
          shares = [
            {
              proto = "virtiofs";
              tag = "chelly-data";
              source = dataDir;
              mountPoint = dataDir;
              readOnly = true;
            }
          ];
          # 既定の prefer は CAP_DAC_READ_SEARCH を保ち、root の virtiofsd が共有の外の
          # 同じ filesystem に届く。
          virtiofsd.inodeFileHandles = "never";
          volumes = [
            {
              image = "home.img";
              mountPoint = "/home";
              size = cfg.diskSize;
            }
          ];
        };

        # 各コンテナの nix が volume の store に直接書く。daemon の取得はコンテナの網を迂回する。
        nix.enable = false;

        networking.useNetworkd = true;
        systemd.network.networks."10-uplink" = {
          matchConfig.MACAddress = "02:00:00:c4:e1:01";
          address = [ "${guestAddress}/${toString prefixLength}" ];
          gateway = [ hostAddress ];
          dns = [ hostAddress ];
        };

        services.openssh = {
          enable = true;
          listenAddresses = [
            {
              addr = guestAddress;
              port = 22;
            }
          ];
          settings = {
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;
            PermitRootLogin = "no";
          };
          # guest の / は tmpfs なので、host key は volume に置いて作り直しても変えない。
          hostKeys = [
            {
              path = "/home/.ssh-host-keys/ssh_host_ed25519_key";
              type = "ed25519";
            }
          ];
        };

        # guest の / は tmpfs で、journal は再起動で消える。console は host の microvm@chelly の journal に
        # 出るので、guest に送信役や認証情報を置かずに、host の journal と同じ先へ残せる。
        services.journald.settings.Journal.ForwardToConsole = true;

        # コンテナが swap を使える量は、remote.nix の --memory-swap が決める。
        zramSwap.enable = true;

        virtualisation.podman.enable = true;
        users.users.${owner} = {
          isNormalUser = true;
          uid = cfg.ownerUid;
          linger = true;
          openssh.authorizedKeys.keys = cfg.authorizedKeys;
          # keep-id のコンテナ内の useradd が求める subuid (100000 + 65536) を収容する。
          autoSubUidGidRange = false;
          subUidRanges = [
            {
              startUid = 100000;
              count = 196608;
            }
          ];
          subGidRanges = [
            {
              startGid = 100000;
              count = 196608;
            }
          ];
        };
        # dataDir の mount が途中の dir を root で作るので、podman の storage を置く home の
        # 中を本人の所有に戻す。
        systemd.tmpfiles.rules = [
          "d /home/${owner} 0700 ${owner} users - -"
          "d /home/${owner}/.local 0755 ${owner} users - -"
          "d /home/${owner}/.local/share 0755 ${owner} users - -"
        ];
      };
    })
  ];
}
