{ self, inputs, ... }:
{
  flake.homeConfigurations.laptop =
    { pkgs, ... }:
    inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;

      modules = [
        self.homeModules.laptop
      ];
    };

  flake.homeModules.laptop =
    { pkgs, ... }:
    {
      nixpkgs.config.allowUnfree = true;
      home.packages = with pkgs; [
        # laptop specific packages
        # stremio-linux-shell
        pixelorama
        vscodium
        gh
        drawy
        tesseract
        duf
        fd
        cmatrix
        ffmpeg
        fzf
        ripgrep
        tlrc
        typst

        # inputs.nix-scribe.packages.${system}.default
        # google-cloud-sdk

        telegram-desktop
        # heroic
        inputs.tray-tui.packages.${system}.tray-tui
        # tray-tui
        inputs.dark-text.packages.${system}.default
        # android-tools
        ani-cli
        cargo
        # filezilla
        # hyprland-workspaces-tui
        # jetbrains.rider
        # jetbrains-toolbox
        # jetbrains.idea
        # jetbrains.pycharm
        # pinta
        # networkmanagerapplet
        nix-prefetch-github
        # obsidian
        onlyoffice-desktopeditors
        qbittorrent
        thunderbird
        timg
        # ungoogled-chromium
        vesktop
        # discord
        pear-desktop
        yt-dlp
        prismlauncher
      ];

      imports = with self.homeModules; [
        bat
        inputs.wallpapers.homeManagerModules.default
        inputs.nix-index-database.homeModules.default
        jujutsu

        i3
        # wpaperd
        # weathr
        helix
        distrobox
        xdg
        btop
        # chromium
        direnv
        fzf
        git
        keepassxc
        mpv
        midi
        nh
        obs
        ssh
        antigravity
        # vicinae
        zathura
        zen
        # kdeconnect
        kitty
        tmux
        zsh
        # fish
        wm
        difftastic
        lazygit
        # mango
        # lan-mouse
      ];

      programs.nix-index.enable = true;
      programs.nix-index-database.comma.enable = true;

      # programs.lan-mouse.settings = {
      #   clients = [
      #     {
      #       hostname = "nixlab";
      #       position = "right";
      #       activate_on_startup = true;
      #     }
      #   ];
      # };
      wallpapers.packs = [
        # "picturesque"
        "alena-aenami"
        # "lain"
      ];

      home.file.".ideavimrc".text = ''
        set clipboard+=unnamedplus
        set relativenumber
      '';
    };

}
