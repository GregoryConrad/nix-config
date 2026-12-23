{
  config,
  lib,
  pkgs,
  k3sConfig,
  ...
}:
{
  boot.kernelModules = [ "rbd" ]; # required for Rook/Ceph's RBD

  environment.systemPackages = [ pkgs.k9s ];

  networking.firewall.allowedTCPPorts = lib.optionals (config.services.k3s.role == "server") [
    6443 # k3s: required so that pods can reach the API server (running on port 6443 by default)
    2379 # k3s, etcd clients: required if using a "High Availability Embedded etcd" configuration
    2380 # k3s, etcd peers: required if using a "High Availability Embedded etcd" configuration
  ];
  networking.firewall.allowedUDPPorts = [
    8472 # k3s, flannel: required if using multi-node for inter-node networking
  ];

  # NOTE: this enables us to use USB devices for rook/ceph, as they are ignored otherwise.
  # Switches all disk devices marked as "usb" to "scsi", which rook/ceph does not ignore.
  # Adapted from https://github.com/rook/rook/issues/14699#issuecomment-2350953135
  services.udev.extraRules = ''
    ACTION=="add", ENV{ID_TYPE}=="disk", ENV{ID_BUS}=="usb", ENV{ID_BUS}="scsi"
    ACTION=="change", ENV{ID_TYPE}=="disk", ENV{ID_BUS}=="usb", ENV{ID_BUS}="scsi"
    ACTION=="online", ENV{ID_TYPE}=="disk", ENV{ID_BUS}=="usb", ENV{ID_BUS}="scsi"
  '';

  # WARN: make sure all k3s nodes have access to this secret in sops!
  sops.secrets.k3sToken = {
    sopsFile = ../../secrets/k3s.yaml;
    key = "token";
  };

  # k3s binds etcd to its Tailscale IP, and exits if that address does not exist yet
  # (such as when a deploy restarts tailscaled and k3s together).
  systemd.services.k3s = {
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    path = [ pkgs.iproute2 ];
    preStart = ''
      for _ in $(seq 60); do
        if [ -n "$(ip -o address show to ${k3sConfig.nodeIP}/32)" ]; then
          exit 0
        fi
        sleep 1
      done
      echo "timed out waiting for ${k3sConfig.nodeIP} to be assigned" >&2
      exit 1
    '';
  };

  services.k3s = k3sConfig // {
    enable = true;
    package = pkgs.k3s_1_35; # NOTE: Rook 1.19 supports Kubernetes 1.35 at most; bump after Rook 1.20
    disable = [ "local-storage" ]; # we are using Rook/Ceph instead
    tokenFile = config.sops.secrets.k3sToken.path;
  };
}
