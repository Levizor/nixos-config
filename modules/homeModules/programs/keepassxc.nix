{
  flake.nixosModules.keepassxc = {
    services.gnome.gnome-keyring.enable = true;
  };

  flake.homeModules.keepassxc =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      db = "${config.home.homeDirectory}/Documents/Passwords.kdbx";

      keepassxc-autostart = pkgs.writeShellApplication {
        name = "keepassxc-autostart";
        runtimeInputs = with pkgs; [
          keepassxc
          libsecret
        ];
        text = ''
          db=${lib.escapeShellArg db}
          pw=""

          # Wait briefly for gnome-keyring on session startup if needed.
          for _ in 1 2 3 4 5; do
            if pw=$(secret-tool lookup application keepassxc database "$db" 2>/dev/null); then
              break
            fi
            sleep 0.5
          done

          if [ -n "$pw" ]; then
            exec keepassxc --minimized --pw-stdin "$db" <<< "$pw"
          else
            exec keepassxc --minimized "$db"
          fi
        '';
      };

      keepass-home = pkgs.writeShellApplication {
        name = "keepass-home";
        runtimeInputs = with pkgs; [
          keepassxc
          libsecret
        ];
        text = ''
          db=${lib.escapeShellArg db}
          if [ ! -f "$db" ]; then
            echo "Database not found: $db" >&2
            exit 1
          fi

          read -rsp "KeePassXC master password: " pw
          echo

          if ! keepassxc-cli db-info -q "$db" <<< "$pw" >/dev/null 2>&1; then
            echo "Invalid master password for $db; nothing stored." >&2
            exit 1
          fi

          secret-tool store \
            --label="KeePassXC (Passwords.kdbx)" \
            application keepassxc \
            database "$db" <<< "$pw"
          unset pw

          echo "Home mode enabled: KeePassXC will auto-unlock at login."
        '';
      };

      keepass-away = pkgs.writeShellApplication {
        name = "keepass-away";
        runtimeInputs = with pkgs; [
          keepassxc
          libsecret
          procps
        ];
        text = ''
          db=${lib.escapeShellArg db}
          secret-tool clear application keepassxc database "$db" || true

          if pgrep -x '\.keepassxc-wrap' >/dev/null 2>&1 || pgrep -x keepassxc >/dev/null 2>&1; then
            keepassxc --lock
          fi

          echo "Away mode enabled: keyring secret cleared and KeePassXC locked."
        '';
      };

      keepass-status = pkgs.writeShellApplication {
        name = "keepass-status";
        runtimeInputs = with pkgs; [ libsecret ];
        text = ''
          db=${lib.escapeShellArg db}
          if secret-tool lookup application keepassxc database "$db" >/dev/null 2>&1; then
            echo "Home mode (auto-unlock at login enabled)"
          else
            echo "Away mode (master password required)"
          fi
        '';
      };
    in
    {
      programs.keepassxc = {
        enable = true;
        # settings = {
        #   General.MinimizeAfterUnlock = false;
        #   Browser = {
        #     Enabled = true;
        #     UpdateBinaryPath = false;
        #   };
        #   FdoSecrets = {
        #     ConfirmAccessItem = true;
        #     Enabled = true;
        #   };
        #   GUI = {
        #     ColorPasswords = true;
        #     MinimizeOnClose = true;
        #     MinimizeToTray = true;
        #     ShowTrayIcon = true;
        #     TrayIconAppearance = "monochrome-light";
        #   };
        #
        #   SSHAgent.Enabled = true;
        # };
      };

      home.packages = [
        pkgs.libsecret
        keepass-home
        keepass-away
        keepass-status
      ];

      systemd.user.services.keepassxc = {
        Unit = {
          Description = "KeePassXC password manager (auto-unlock via GNOME Keyring)";
          After = [ "graphical-session.target" ];
          PartOf = [ "graphical-session.target" ];
        };

        Service = {
          Type = "simple";
          ExecStart = lib.getExe keepassxc-autostart;
          Restart = "no";
        };

        Install = {
          WantedBy = [ "graphical-session.target" ];
        };
      };
    };
}
