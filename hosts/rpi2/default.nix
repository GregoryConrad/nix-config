{
  lib,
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

  # Almost nothing is prebuilt for 32-bit ARM and the Pi is too slow to build for itself,
  # so cross-compile everything.
  nixpkgs.buildPlatform = "aarch64-linux";
  nixpkgs.hostPlatform = lib.mkForce "armv7l-linux"; # nixos-raspberrypi sets aarch64

  boot.loader.raspberry-pi = {
    variant = "2";
    bootloader = "kernel";
    firmwarePackage = pkgs.raspberrypifw;
  };
  boot.kernelPackages = pkgs.linuxPackages_rpi02; # 32-bit builds of this are for the Pi 2 as well
  hardware.raspberry-pi.config.all.options.arm_64bit.enable = lib.mkForce false;

  # Keep it light: it's wired, and nothing on a Pi 2 needs extra firmware
  networking.networkmanager.enable = lib.mkForce false;
  hardware.enableRedistributableFirmware = lib.mkForce false;
  documentation.enable = false;

  # Only has 1 GB of RAM
  zramSwap.enable = true;

  # These don't cross-compile to 32-bit ARM
  programs.fish.enable = lib.mkForce false;
  system.tools.nixos-generate-config.enable = false; # because of its bcachefs-tools
  boot.supportedFilesystems.xfs = lib.mkForce false;

  time.timeZone = "America/New_York";

  users.users.${username} = {
    isNormalUser = true;
    description = username;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keyFiles = [ ../../deploy/authorized_keys.pub ];
  };

  # See the note in ../rpi5/default.nix before changing this
  system.stateVersion = "26.05";
}
