# Raspberry Pi 2 Model B V1.1 (32-bit ARM), used as an offsite backup target.
{
  lib,
  modulesPath,
  pkgs,
  username,
  nixos-raspberrypi,
  ...
}:
{
  # NOTE: nixos-raspberrypi has the parts for a Pi 2, but no raspberry-pi-2 module to put them together.
  # This follows its raspberry-pi-3 module.
  imports = with nixos-raspberrypi.nixosModules; [
    default
    sd-image
    ./garage.nix
  ];
  disabledModules = [ "${modulesPath}/profiles/base.nix" ]; # rescue tools; slow to compile

  # Almost nothing is prebuilt for 32-bit ARM and the Pi is too slow to build for itself,
  # so cross-compile everything.
  nixpkgs.buildPlatform = "aarch64-linux";
  nixpkgs.hostPlatform = lib.mkForce "armv7l-linux"; # nixos-raspberrypi sets aarch64

  boot.loader.raspberry-pi = {
    variant = "2";
    bootloader = "kernel";
    firmwarePackage = pkgs.raspberrypifw;
  };
  boot.kernelPackages = pkgs.linuxPackagesFor (pkgs.linux_rpi02.override { rpiModel = "2"; });
  hardware.raspberry-pi.config.all.options.arm_64bit.enable = lib.mkForce false;
  hardware.enableRedistributableFirmware = lib.mkForce false; # nothing on a Pi 2 needs it

  # Only has 1 GB of RAM
  zramSwap.enable = true;

  # Wired only, so skip NetworkManager and everything it would need compiled
  networking.networkmanager.enable = lib.mkForce false;
  networking.useNetworkd = true;

  documentation.enable = false;

  time.timeZone = "America/New_York";

  users.users.${username} = {
    isNormalUser = true;
    description = username;
    shell = pkgs.fish;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keyFiles = [ ../../deploy/authorized_keys.pub ];
  };

  # See the note in ../rpi5/default.nix before changing this
  system.stateVersion = "26.05";
}
