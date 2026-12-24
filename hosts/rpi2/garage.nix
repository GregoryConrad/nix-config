# S3 server for Immich's backups: https://github.com/GregoryConrad/nix-config/issues/23
{ pkgs, ... }:
let
  drive = "/mnt/backup";
  dataDir = "${drive}/garage";
  secrets = "${dataDir}/rpc-secret.env";
in
{
  # The external drive, formatted with: mkfs.btrfs -L backup /dev/sdX
  boot.supportedFilesystems = [ "btrfs" ];
  fileSystems.${drive} = {
    device = "/dev/disk/by-label/backup";
    fsType = "btrfs";
    options = [
      "noatime"
      "nofail" # still boot (and stay reachable) without the drive
    ];
  };

  services.garage = {
    enable = true;
    package = (pkgs.garage_2.override { withWebAdmin = false; }).overrideAttrs (old: {
      # Link-time optimization needs more memory than the Mac's Linux builder has
      env = (old.env or { }) // {
        CARGO_PROFILE_RELEASE_LTO = "off";
      };
    });
    environmentFile = secrets;
    settings = {
      metadata_dir = "${dataDir}/meta";
      data_dir = "${dataDir}/data";
      db_engine = "sqlite"; # the default, LMDB, isn't suited to 32-bit
      metadata_auto_snapshot_interval = "24h";
      replication_factor = 1;
      rpc_bind_addr = "127.0.0.1:3901";
      rpc_public_addr = "127.0.0.1:3901";
      s3_api = {
        s3_region = "garage";
        api_bind_addr = "[::]:3900";
      };
    };
  };

  # Only reachable over Tailscale
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 3900 ];

  # Files on the external drive need an owner that stays the same across restarts
  users.users.garage = {
    isSystemUser = true;
    group = "garage";
  };
  users.groups.garage = { };
  systemd.services.garage = {
    requires = [ "garage-setup.service" ];
    after = [ "garage-setup.service" ];
    unitConfig.RequiresMountsFor = drive;
    serviceConfig = {
      DynamicUser = false;
      User = "garage";
      Group = "garage";
    };
  };

  # Garage needs an RPC secret even with a single node. Nothing else uses it, so make one on first boot.
  systemd.services.garage-setup = {
    unitConfig.RequiresMountsFor = drive;
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };
    path = [ pkgs.openssl ];
    script = ''
      install -d -o garage -g garage ${dataDir} ${dataDir}/meta ${dataDir}/data
      if [ ! -s ${secrets} ]; then
        echo "GARAGE_RPC_SECRET=$(openssl rand -hex 32)" > ${secrets}
      fi
    '';
  };
}
