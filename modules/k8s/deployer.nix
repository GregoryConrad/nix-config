# NOTE: only one node in the cluster should be given this module.
# See: https://docs.k3s.io/installation/packaged-components#user-addons
{ config, pkgs, ... }:
let
  immichTag = "v4.0.1";
  immichPostgresImage = "ghcr.io/tensorchord/cloudnative-vectorchord:18.6-1.1.1";
  immichLibraryPvcName = "immich-library-pvc"; # WARN: DO NOT CHANGE!!
  immichLibraryPvcSize = "200Gi"; # WARN: increase only; do not decrease!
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
        version = "1.21.5";
        hash = "sha256-+H9G4Iw4RrhAt4onR43SgOjM2twIBkM/aj//5+0ruTk=";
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
        version = "1.1.1";
        hash = "sha256-cXemjP9XSB8E+2K/yhKO9Uk0crcaK5qYR8H9JfuxS04=";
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
        version = "1.21.5";
        hash = "sha256-zaNDwYVCSS1rWowQBQTpetZ0eqUF8WAUpOfKE9N27a0=";
        targetNamespace = "rook-ceph";
        createNamespace = true;
        values = {
          # https://github.com/rook/rook/blob/master/deploy/charts/rook-ceph-cluster/values.yaml
          toolbox.enabled = true;

          # Ceph 20.2.3 - 20.2.6 crash disks on hosts with 16 KB memory pages (both Pis) without this.
          # NOTE: remove once on a release with https://github.com/ceph/ceph/pull/72073
          # https://tracker.ceph.com/issues/79141
          configOverride = ''
            [osd]
            bluefs_wal_envelope_mode = false
          '';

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
        version = "0.47.0";
        hash = "sha256-+czMWPu0o9o5OkgqxzQV/WtCZmmZyPHP6EadEJSlvi8=";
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
        version = "0.30.0";
        hash = "sha256-mT2oMfbvjdOLjSLaiKTCH8TVpSDAKhzu5M3k9ZPnfDw=";
        targetNamespace = "cnpg-system";
        createNamespace = true;
      };
      immich-cnpg-cluster = {
        # https://github.com/cloudnative-pg/charts/tree/main/charts/cluster
        name = "cluster";
        repo = "https://cloudnative-pg.github.io/charts";
        version = "0.9.0";
        hash = "sha256-lbI+5Lfisk167AOptqe3Uc5Cx0R/EpmjRGB2SkOo8DA=";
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
        version = "0.14.0";
        hash = "sha256-zC5xuyLW8+SpoQ8jimH+pXxvQK3sDCLP0dHsIrS6GBo=";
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
          # Stop the old pod before starting the new one: the library volume only attaches to one node
          # at a time, so upgrades would hang whenever the new pod lands on a different node.
          server.controllers.main.strategy = "Recreate";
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
        version = "1.106.6";
        hash = "sha256-fa41SwwDZIJVLWN8J3RMRxLy/M7P9FexorKHz9fD5V8=";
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
