# Desktop applications configuration
{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.modules.home.gui.desktop;
in

{
  options.modules.home.gui.desktop = {
    enable = lib.mkEnableOption "desktop home module";
    kitty = lib.mkEnableOption "kitty terminal";
    firefox = lib.mkEnableOption "firefox browser";
    spotify = lib.mkEnableOption "spotify music player";
    element = {
      enable = lib.mkEnableOption "element matrix client";

      settings = lib.mkOption {
        type = lib.types.submodule {
          options = {
            startInTray = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Start Element hidden in system tray";
            };
            minimizeToTray = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Minimize to tray instead of closing";
            };
            autoHideMenuBar = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Auto-hide the menu bar";
            };
            spellCheckerEnabled = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Enable spell checker";
            };
            openAtLoginMinimised = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Open Element at login, minimised to tray";
            };
            warnBeforeExit = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Warn before exiting Element";
            };
            locale = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ "en" ];
              description = "Locale preferences";
            };
          };
        };
        default = { };
        description = "Element desktop settings";
      };
    };
    darkMode = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable dark mode preference";
    };
  };

  config = lib.mkIf cfg.enable {
    # Kitty terminal
    programs.kitty = lib.mkIf cfg.kitty {
      enable = true;
      font = {
        name = "Fira Code";
        size = lib.mkDefault 12;
      };
      settings = {
        confirm_os_window_close = lib.mkDefault 0;
        enable_audio_bell = lib.mkDefault false;
        window_padding_width = lib.mkDefault 10;
      };
      themeFile = lib.mkDefault "Catppuccin-Mocha";
    };

    # Firefox
    programs.firefox = lib.mkIf cfg.firefox {
      enable = true;
      configPath = lib.mkDefault "${config.xdg.configHome}/mozilla/firefox";
      profiles.default = {
        id = 0;
        name = "default";
        isDefault = true;
        # Reuse the pre-existing profile directory (created 13. Okt) so installed
        # extensions — notably the 1Password browser extension — are preserved.
        # Home Manager's default creates an empty 'default' profile which orphans
        # the real profile and its extensions.
        path = "o7xcohfs.default";
        settings = {
          "font.name.monospace.x-western" = "Fira Code";
          # WebSerial (Web Serial API). Enabled by default since FF 151, but
          # pin it on in case a future stabled pref-gate regresses it.
          "dom.webserial.enabled" = true;
          "browser.theme.content-theme" = lib.mkIf cfg.darkMode 0;
          "browser.theme.toolbar-theme" = lib.mkIf cfg.darkMode 0;
        };
      };
      # Declarative extension install via the ExtensionSettings policy, straight
      # from addons.mozilla.org. No NUR / firefox-addons input needed.
      policies.ExtensionSettings = {
        "uBlock0@raymondhill.net" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
          installation_mode = "force_installed";
        };
        "{d634138d-c276-4fc8-924b-40a0ea21d284}" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/1password-password-manager/latest.xpi";
          installation_mode = "force_installed";
        };
      };
      # Native-messaging bridge for Mailvelope's GnuPG backend. Mailvelope talks
      # to gpgme-json over stdio instead of using OpenPGP.js, which is what lets
      # it drive the Token2 card (OpenPGP.js cannot reach an OpenPGP smartcard).
      # gpgme-json lives in gpgme's dev output, not its bin.
      nativeMessagingHosts = [
        (pkgs.writeTextFile {
          name = "gpgmejson";
          destination = "/lib/mozilla/native-messaging-hosts/gpgmejson.json";
          text = builtins.toJSON {
            name = "gpgmejson";
            description = "JavaScript binding for GnuPG";
            path = "${pkgs.gpgme.dev}/bin/gpgme-json";
            type = "stdio";
            allowed_extensions = [ "jid1-AQqSMBYb0a8ADg@jetpack" ];
          };
        })
      ];
    };

    # GUI applications
    home.packages = lib.mkMerge [
      (lib.mkIf cfg.spotify (with pkgs; [ spotify ]))
      # The wrapper flag, not the `safeStorageBackend` key in electron-config.json:
      # Chromium only auto-detects a keyring on KDE/GNOME and picks `basic_text`
      # under Hyprland, so Element shows "System unsupported" and will not open
      # its database. A backend recorded in that JSON is worse than useless —
      # Element relaunches with the OLD one and ignores this flag. The daemon
      # this names comes from profiles/desktops/hyprland.nix.
      (lib.mkIf cfg.element.enable [
        (pkgs.element-desktop.override {
          commandLineArgs = "--password-store=gnome-libsecret";
        })
      ])
      # wl-clipboard (wl-copy/wl-paste): Wayland clipboard CLI for terminals
      (lib.mkIf cfg.kitty [ pkgs.wl-clipboard ])
    ];

    # Element Matrix client
    # config.json is read-only: Element never writes it, a store symlink is fine.
    xdg.configFile."Element/config.json" = lib.mkIf cfg.element.enable {
      text = builtins.toJSON {
        default_server_config = {
          "m.homeserver" = {
            base_url = "https://matrix-client.matrix.org";
            server_name = "matrix.org";
          };
          "m.identity_server" = {
            base_url = "https://vector.im";
          };
        };
        disable_custom_urls = false;
        disable_guests = true;
        disable_login_language_selector = false;
        disable_3pid_login = false;
        force_verification = false;
        brand = "Element";
        integrations_ui_url = "https://scalar.vector.im/";
        integrations_rest_url = "https://scalar.vector.im/api";
        integrations_widgets_urls = [
          "https://scalar.vector.im/_matrix/integrations/v1"
          "https://scalar.vector.im/api"
          "https://scalar-staging.vector.im/_matrix/integrations/v1"
          "https://scalar-staging.vector.im/api"
          "https://scalar-staging.riot.im/scalar/api"
        ];
        default_widget_container_height = 280;
        default_country_code = "GB";
        show_labs_settings = false;
        features = { };
        default_federate = true;
        default_theme = if cfg.darkMode then "dark" else "light";
        room_directory = {
          servers = [ "matrix.org" ];
        };
        enable_presence_by_hs_url = {
          "https://matrix.org" = false;
          "https://matrix-client.matrix.org" = false;
        };
        setting_defaults = {
          breadcrumbs = true;
          # Show latest-message previews under each room in the room list.
          "RoomList.showMessagePreview" = true;
        };
        jitsi = {
          preferred_domain = "meet.element.io";
        };
        element_call = {
          url = "https://call.element.io";
          participant_limit = 8;
          brand = "Element Call";
        };
        map_style_url = "https://api.maptiler.com/maps/streets/style.json?key=fU3vlMsMn4Jb6dnEIFsx";
      };
    };

    # electron-config.json is NOT managed as an xdg.configFile: home-manager
    # always deploys files as read-only (symlink or 0444 copy), but Element
    # Desktop WRITES this file at startup (locale, safeStorage, tray prefs).
    # A read-only path makes that write fail with EROFS and the app never
    # opens. So we seed defaults once via activation and let Element own the
    # writable file afterwards (preserves safeStorage keys at runtime).
    home.activation.elementElectronConfig = lib.mkIf cfg.element.enable (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              f="$HOME/.config/Element/electron-config.json"
              mkdir -p "$HOME/.config/Element"
              # Drop a stale home-manager store symlink (read-only) so it doesn't shadow the real file.
              if [[ -L "$f" ]] && [[ "$(readlink -f "$f")" == /nix/store/* ]]; then
                rm -f -- "$f"
              fi
              # Seed defaults once; afterwards Element owns and WRITES this file, preserving
              # runtime changes (safeStorage keys, tray prefs) across rebuilds.
              if [[ ! -e "$f" ]]; then
                cat > "$f" <<'EOF'
        ${builtins.toJSON {
          warnBeforeExit = cfg.element.settings.warnBeforeExit;
          minimizeToTray = cfg.element.settings.minimizeToTray;
          spellCheckerEnabled = cfg.element.settings.spellCheckerEnabled;
          autoHideMenuBar = cfg.element.settings.autoHideMenuBar;
          disableHardwareAcceleration = false;
          enableContentProtection = false;
          openAtLoginMinimised = cfg.element.settings.openAtLoginMinimised;
          locale = cfg.element.settings.locale;
        }}
        EOF
                chmod 600 "$f"
              fi
      ''
    );

    # Dark mode preference
    dconf.settings = lib.mkIf cfg.darkMode {
      "org/gnome/desktop/interface" = {
        color-scheme = "prefer-dark";
      };
    };
  };
}
