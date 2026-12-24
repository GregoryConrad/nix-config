# NOTE: only one node in the cluster should be given this module.
# See: https://docs.k3s.io/installation/packaged-components#user-addons
{ config, pkgs, ... }:
let
  immichTag = "v2.7.5"; # NOTE: what is actually live; v3+ is a one-way database migration
  immichPostgresImage = "ghcr.io/tensorchord/cloudnative-vectorchord:18.3-1.1.1";
  immichLibraryPvcName = "immich-library-pvc"; # WARN: DO NOT CHANGE!!
  immichLibraryPvcSize = "100Gi"; # WARN: increase only; do not decrease!
  immichPostgresDbSize = "4Gi"; # WARN: increase only; do not decrease!
in
{
  imports = [ ./chart-defaults.nix ];

  services.k3s = {
    autoDeployCharts = {
      rook-ceph = {
        # https://rook.io/docs/rook/latest-release/Helm-Charts/operator-chart/
        name = "rook-ceph";
        repo = "https://charts.rook.io/release";
        version = "1.20.11";
        hash = "sha256-AjAXc9zFbG7s6IcLmNClTQc5ix7BTiSZxzjhNP2UJms=";
        targetNamespace = "rook-ceph";
        createNamespace = true;
        values = {
          # https://github.com/rook/rook/blob/master/deploy/charts/rook-ceph/values.yaml
          enableDiscoveryDaemon = true; # for "Physical Disks" in Ceph dashboard
        };
      };
      ceph-csi-drivers = {
        # https://rook.io/docs/rook/latest-release/Helm-Charts/csi-drivers-chart/
        # NOTE: keep on the same minor version as the ceph-csi-operator dependency of the rook-ceph chart.
        name = "ceph-csi-drivers";
        repo = "https://ceph.github.io/ceph-csi-operator";
        version = "1.0.5";
        hash = "sha256-LqgOHy7QhY/q0dGECY5k74ucEv2LRm8vT/OVUFeREP4=";
        targetNamespace = "rook-ceph";
        createNamespace = true;
        extraFieldDefinitions.spec.forceConflicts = true; # Rook created these resources before 1.20
        values = {
          # https://github.com/rook/rook/blob/master/deploy/charts/ceph-csi-drivers/values.yaml
          operatorConfig = {
            namespace = "rook-ceph";
            driverSpecDefaults = {
              clusterName = "rook-ceph";
              imageSet.name = "rook-csi-operator-image-set-configmap";
              nodePlugin.priorityClassName = "system-node-critical";
              controllerPlugin.priorityClassName = "system-cluster-critical";
            };
          };

          drivers = {
            # WARN: the nodePlugin/controllerPlugin settings must be here and not in driverSpecDefaults,
            # since the chart always gives each driver its own (empty) values, which take precedence.
            rbd = {
              enabled = true;
              name = "rook-ceph.rbd.csi.ceph.com"; # WARN: DO NOT CHANGE!! Existing volumes refer to this.

              # https://rook.io/docs/rook/latest-release/Getting-Started/Prerequisites/prerequisites/?h=nix#nixos
              nodePlugin.volumes = [
                {
                  volume = {
                    name = "lib-modules";
                    hostPath.path = "/run/booted-system/kernel-modules/lib/modules/";
                  };
                  mount = {
                    name = "lib-modules";
                    mountPath = "/lib/modules";
                    readOnly = true;
                  };
                }
                {
                  volume = {
                    name = "host-nix";
                    hostPath.path = "/nix";
                  };
                  mount = {
                    name = "host-nix";
                    mountPath = "/nix";
                    readOnly = true;
                  };
                }
              ];

              controllerPlugin = {
                hostNetwork = true; # the Ceph daemons are on the host network, too
                replicas = 2;
                deploymentStrategy.type = "Recreate"; # host ports would conflict in a rolling update
              };
            };
            cephfs.enabled = false; # NOTE: not using CephFS right now; save on some resources
            nfs.enabled = false;
            nvmeof.enabled = false;
          };
        };
      };
      rook-ceph-cluster = {
        # https://rook.io/docs/rook/latest-release/Helm-Charts/ceph-cluster-chart/
        name = "rook-ceph-cluster";
        repo = "https://charts.rook.io/release";
        version = "1.20.11";
        hash = "sha256-n0u9z+xvaC8VWA9k9ndsFZo28cJECEH8qaTA6OIibyM=";
        targetNamespace = "rook-ceph";
        createNamespace = true;
        values = {
          # https://github.com/rook/rook/blob/master/deploy/charts/rook-ceph-cluster/values.yaml
          toolbox.enabled = true;
          cephClusterSpec = {
            dataDirHostPath = "/var/lib/rook";
            network.provider = "host";
            crashCollector.daysToRetain = 365;
            dashboard.ssl = false; # using Tailscale Ingress, which handles SSL for us

            # Move the Ceph daemons' own keys to the AES256K type that Ceph 20.2.4 asks for.
            # NOTE: the keys used to mount volumes stay as they are; AES256K there needs Linux >= 7.0.
            # https://rook.io/docs/rook/latest-release/Storage-Configuration/Advanced/cephx-key-rotation/
            security.cephx.daemon = {
              keyRotationPolicy = "KeyGeneration";
              keyGeneration = 2; # increase to rotate the keys again
            };

            mgr.modules = [
              # Leaks memory or crashes the manager on Ceph 20.2.2 - 20.2.4.
              # NOTE: "Physical Disks" in the Ceph dashboard needs this.
              # https://rook.io/docs/rook/latest-release/Upgrade/ceph-upgrade/#disable-the-rook-mgr-module
              {
                name = "rook";
                enabled = false;
              }
            ];

            storage = {
              useAllNodes = false;
              useAllDevices = false;
              allowDeviceClassUpdate = true;
              allowOsdCrushWeightUpdate = true;
              nodes = [
                {
                  name = "optimus";
                  devices = [
                    { name = "/dev/disk/by-id/ata-WDC_WD10EZEX-75ZF5A0_WD-WMC1S5660016"; }
                  ];
                }
                {
                  name = "rpi5";
                  devices = [
                    { name = "/dev/disk/by-id/nvme-CT2000P310SSD8_254554493560"; }
                  ];
                }
                {
                  name = "octopi";
                  devices = [
                    { name = "/dev/disk/by-id/usb-Seagate_Backup+_Mac_SL_NA5P7VX5-0:0"; }
                  ];
                }
              ];
            };

            # NOTE: the default CPU requests for these are a little high.
            # Given we are dealing with some raspberry pis, which only have 4 cores,
            # disable the CPU requests entirely.
            resources.mgr.requests.cpu = null;
            resources.mon.requests.cpu = null;
            resources.osd.requests.cpu = null;
            resources.cleanup.requests.cpu = null;
          };

          # NOTE: we are disabling the default CephFilesystem + CephObjectStore
          # since we don't need them and they consume a ton of resources.
          # Consider re-enabling cephFileSystems if/when we get more powerful hardware
          # and wish to migrate immich over to CephFS.
          cephFileSystems = [ ];
          cephObjectStores = [ ];

          # https://rook.io/docs/rook/latest/Storage-Configuration/Monitoring/ceph-dashboard/
          ingress.dashboard = {
            ingressClassName = "tailscale";
            host.name = "ceph-dashboard";
            tls = [ { hosts = [ "ceph-dashboard" ]; } ];
          };
        };
      };
      headlamp = {
        # https://github.com/kubernetes-sigs/headlamp/tree/main/charts/headlamp
        name = "headlamp";
        repo = "https://kubernetes-sigs.github.io/headlamp";
        version = "0.44.0";
        hash = "sha256-Auo/ATHMjsAtZH3/U4Aur49+jZQoz3tcRkhIY1LVf4U=";
        targetNamespace = "kube-system";
        createNamespace = true;
        values = {
          ingress = {
            enabled = true;
            ingressClassName = "tailscale";
            tls = [ { hosts = [ "headlamp" ]; } ];
            hosts = [
              {
                host = "headlamp";
                paths = [
                  {
                    path = "/";
                    type = "Prefix";
                  }
                ];
              }
            ];
          };
        };
      };
      cloudnative-pg = {
        # https://github.com/cloudnative-pg/charts/tree/main/charts/cloudnative-pg
        name = "cloudnative-pg";
        repo = "https://cloudnative-pg.github.io/charts";
        version = "0.29.0";
        hash = "sha256-Zo4GX/U1CNWCOHiP01s1WpJQYIQ2KalR3w5qk2Lm0y8=";
        targetNamespace = "cnpg-system";
        createNamespace = true;
      };
      immich-cnpg-cluster = {
        # https://github.com/cloudnative-pg/charts/tree/main/charts/cluster
        name = "cluster";
        repo = "https://cloudnative-pg.github.io/charts";
        version = "0.8.1";
        hash = "sha256-xDh1M+ZlgaKT6iWSg3pkXgC+jC/MFsFSDB93WzzOHX4=";
        targetNamespace = "immich";
        createNamespace = true;
        values = {
          # https://github.com/cloudnative-pg/charts/blob/main/charts/cluster/values.yaml
          cluster.instances = 3;
          cluster.imageName = immichPostgresImage;
          cluster.storage.size = immichPostgresDbSize;
          cluster.storage.storageClass = "ceph-block";
          cluster.postgresql.shared_preload_libraries = [ "vchord.so" ];
          cluster.initdb = {
            database = "immich";
            owner = "immich";
            postInitApplicationSQL = [ "ALTER USER immich WITH SUPERUSER;" ];
          };
        };
      };
      immich = {
        # https://github.com/immich-app/immich-charts
        name = "immich";
        repo = "oci://ghcr.io/immich-app/immich-charts/immich";
        version = "0.13.1";
        hash = "sha256-3yweC+LQ5/54bnqrLyFMiyE5TbeE8SnpU2pzM+bIFno=";
        targetNamespace = "immich";
        createNamespace = true;
        values = {
          # https://github.com/immich-app/immich-charts/blob/main/charts/immich/values.yaml
          immich.persistence.library.existingClaim = immichLibraryPvcName;
          valkey.enabled = true;
          controllers.main.containers.main = {
            image.tag = immichTag;
            env.DB_URL.valueFrom.secretKeyRef = {
              name = "immich-cnpg-cluster-app";
              key = "uri";
            };
          };
          server.ingress.main = {
            enabled = true;
            className = "tailscale";
            tls = [ { hosts = [ "immich" ]; } ];
            hosts = [
              {
                host = "immich";
                paths = [ { path = "/"; } ];
              }
            ];
          };
        };
      };
      tailscale-operator = {
        # https://github.com/tailscale/tailscale/tree/main/cmd/k8s-operator/deploy
        name = "tailscale-operator";
        repo = "https://pkgs.tailscale.com/helmcharts";
        version = "1.102.2";
        hash = "sha256-FAWqw4t1rgYVgjR3Y7PTXZg4THpqZgn6i02B8EqGGHo=";
        targetNamespace = "tailscale";
        createNamespace = true;
      };
    };

    manifests.immich-pvc.content = {
      apiVersion = "v1";
      kind = "PersistentVolumeClaim";
      metadata = {
        name = immichLibraryPvcName;
        namespace = "immich";
      };
      spec = {
        storageClassName = "ceph-block";
        accessModes = [ "ReadWriteOnce" ];
        resources.requests.storage = immichLibraryPvcSize;
      };
    };
  };

  # WARN: make sure the node assigned to be the leader has access to this secret!
  sops.secrets.tailscale-oauth = {
    sopsFile = ../../secrets/tailscale-oauth.env;
    format = "dotenv";
  };

  systemd.services.tailscale-operator-secret = {
    description = "K8s Tailscale operator OAuth secret creation";
    after = [ "k3s.service" ];
    wants = [ "k3s.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.k3s ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };

    script = ''
      set -euo pipefail

      until k3s kubectl describe namespace tailscale >/dev/null 2>&1; do
        sleep 1
      done

      source ${config.sops.secrets.tailscale-oauth.path}

      k3s kubectl -n tailscale create secret generic operator-oauth \
        --from-literal=client_id="$CLIENT_ID" \
        --from-literal=client_secret="$CLIENT_SECRET" \
        --dry-run=client -o yaml | k3s kubectl apply -f -
    '';
  };
}
