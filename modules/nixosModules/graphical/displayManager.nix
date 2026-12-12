{

  flake.nixosModules.ly = {
    services = {
      displayManager.ly = {
        enable = true;
        settings = {
          animation = "matrix";
          hide_borders = true;
          session_log = false;
        };
      };
    };
  };

  flake.nixosModules.noctalia-greeter =
    {
      config,
      lib,
      options,
      ...
    }:
    {
      services.displayManager.noctalia-greeter = {
        enable = true;
        passwordlessSyncUsers = [ config.user ];
        cursorTheme = lib.mkIf (options ? stylix) {
          package = config.stylix.cursor.package;
          name = config.stylix.cursor.name;
        };
        settings = {
          session.default = "niri";
          user.default = config.user;
          cursor.size = lib.mkIf (options ? stylix) config.stylix.cursor.size;
        };
      };
    };
}
