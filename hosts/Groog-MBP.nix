{
  # Used for backwards compatibility, please read the changelog before changing.
  # darwin-rebuild changelog
  system.stateVersion = 6;

  nixpkgs.config.allowUnfree = true;

  homebrew.casks = [
    "etcher"
    "google-chrome"
    "ultimaker-cura"
    "zoom"
  ];
}
