{
  nix.gc.automatic = true;
  nix.linux-builder.enable = true;
  nix.linux-builder.config.virtualisation.cores = 8;
  nix.linux-builder.config.virtualisation.darwin-builder.memorySize = 8 * 1024; # MB; the default (3 GB) is too little to build rpi2
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
}
