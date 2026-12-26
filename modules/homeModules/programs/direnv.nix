{
  flake.homeModules.direnv = {
    programs.direnv = {
      enable = true;
      silent = true;
      enableZshIntegration = true;
      enableFishIntegration = true;
      nix-direnv.enable = true;
    };
  };
}
