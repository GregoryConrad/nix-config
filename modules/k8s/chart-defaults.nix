# Defaults for every chart in services.k3s.autoDeployCharts.
{ lib, ... }:
{
  options.services.k3s.autoDeployCharts = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        {
          # k3s only re-runs Helm when the HelmChart resource changes, and the chart's URL is the same
          # for every version. Without this, bumping just a chart's version/hash can do nothing.
          # NOTE: can be removed if the NixOS module starts setting this itself.
          config.extraFieldDefinitions.spec.version = config.version;
        }
      )
    );
  };
}
