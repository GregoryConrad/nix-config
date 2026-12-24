{
  self,
  deploy-rs,
  ...
}:
let
  mkNode = hostname: system: {
    inherit hostname;
    profiles.system.path =
      deploy-rs.lib."${system}".activate.nixos
        self.nixosConfigurations."${hostname}";
  };
in
{
  user = "root";
  sshUser = "deploy"; # NOTE: this is the "deploy" user from /hosts/modules/management.nix
  nodes = {
    # NOTE: also update /.github/workflows/deploy.yaml for new nodes
    optimus = mkNode "optimus" "x86_64-linux";
    rpi5 = mkNode "rpi5" "aarch64-linux";
    octopi = mkNode "octopi" "aarch64-linux";

    # deploy-rs has no 32-bit ARM packages, so build its activation script with the host's own pkgs
    rpi2 = {
      hostname = "rpi2";
      profiles.system.path =
        let
          host = self.nixosConfigurations.rpi2;
        in
        (host.pkgs.extend deploy-rs.overlays.default).deploy-rs.lib.activate.nixos host;
    };
  };
}
