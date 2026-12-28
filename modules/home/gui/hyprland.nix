# Hyprland session: compositor config, bar, launcher, locker.
#
# The HOME half of profiles/desktops/hyprland.nix, and the sibling of niri.nix —
# same session stack (fuzzel, cliphist, hyprlock, wlogout), different
# compositor and a different bar. Read that file for the reasoning behind the
# shared parts; this one only explains what is Hyprland-specific.
#
# The BAR differs from niri on purpose: niri runs noctalia, this runs wayle.
# Both are full shells rather than bars — wayle draws the bar, the OSD, the
# notification popups and the tray from one process — but wayle is the smaller
# of the two and does not also want to own the launcher and session menu, which
# here stay fuzzel and wlogout.
#
# The session stack is repeated rather than shared on purpose: this module is
# meant to be evaluated INSTEAD of niri.nix while trying Hyprland out, and
# folding the two into a shared "session" module would have meant refactoring
# the live niri session to add a second consumer. The `assertions` block below
# makes enabling both fail loudly instead of silently doubling every list.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.home.desktops.hyprland;

  wallpaper = pkgs.nixos-artwork.wallpapers.catppuccin-mocha.gnomeFilePath;

  # The idle daemon's off/on command, and the reason it is a script rather than
  # an inline `hyprctl dispatch dpms off`.
  #
  # Under a Lua config `hyprctl dispatch <x>` does not run hyprlang, it evaluates
  # `hl.dispatch(<x>)` (src/ipc/s1/Commands.cpp:1344-1361) — so the hyprlang form
  # `dpms off`, which is what every hypridle example and the Home Manager option
  # docs themselves show, is a Lua syntax error and the screen never blanks.
  # The argument has to be the Lua expression `hl.dsp.dpms("off")`, quotes
  # included, and getting that through hypridle's `sh -c` intact is exactly the
  # kind of two-layer quoting that breaks silently later. One script, one place.
  hypr-dpms = pkgs.writeShellScriptBin "hypr-dpms" ''
    exec ${pkgs.hyprland}/bin/hyprctl dispatch "hl.dsp.dpms(\"''${1:-toggle}\")"
  '';

  # The key list, printed from `hyprctl binds` so it cannot drift from
  # binds.lua. The descriptions live on the binds themselves; this only
  # formats them. Run `hypr-keys` in a terminal, or Mod+G for fuzzel.
  hypr-keys = pkgs.writeShellScriptBin "hypr-keys" ''
    exec ${pkgs.python3}/bin/python3 ${./hyprland/keybind-list.py} "$@"
  '';

  # Same glyph the niri session's bar uses for the same warning. Ported from
  # modules/home/gui/niri/plugins/kernel-pending, which could only run inside
  # noctalia's plugin host; this session needs the test as a plain script
  # because the shell has no plugin API -- a `custom` module is the equivalent.
  #
  # Prints JSON with empty text when the booted system matches the profile, and
  # `hide-if-empty` below then removes the module, so it costs nothing until a
  # reboot is actually due.
  kernel-pending = pkgs.writeShellScriptBin "kernel-pending" ''
    exec ${pkgs.python3}/bin/python3 ${./hyprland/kernel-pending.py}
  '';

in
{
  options.modules.home.desktops.hyprland.enable =
    lib.mkEnableOption "the Hyprland session (config + bar + launcher + locker)";

  config = lib.mkIf cfg.enable {
    # Two session modules at once does not conflict at eval time for anything
    # that is a list — `programs.wlogout.layout` CONCATENATES, so the power menu
    # would quietly grow a second set of six buttons. In practice enabling both
    # dies earlier and louder on `pointerCursor.package` (set by this module and
    # by niri.nix, and a plain option cannot be defined twice — verified by
    # enabling both and evaluating). This assertion is the backstop for the case
    # where that particular collision stops being the first one hit.
    assertions = [
      {
        assertion = !config.modules.home.desktops.niri.enable;
        message = ''
          modules.home.desktops.hyprland and modules.home.desktops.niri are both
          enabled, but each carries a whole session stack. Disable one.
        '';
      }
    ];

    # ── Compositor ────────────────────────────────────────────────────────
    wayland.windowManager.hyprland = {
      enable = true;

      # The NixOS module (profiles/desktops/hyprland.nix) owns the package and
      # the portal. Letting Home Manager install a second copy would put a
      # differently-patched Hyprland on PATH than the session actually runs.
      package = null;
      portalPackage = null;

      # MANDATORY, not decoration. Home Manager resolves the default from
      # stateVersion (26.05+ ⇒ "lua", ours is 24.11 ⇒ "hyprlang"), and Hyprland
      # 0.57 has no hyprlang provider at all: a `.conf` fails with "attempt to
      # call a nil value (global 'general')" and the session comes up on bare
      # defaults with none of this config applied.
      configType = "lua";

      # `systemd.enable` stays at its default of true. It is what makes the
      # session reach graphical-session.target — Hyprland starts
      # hyprland-session.target itself (src/Compositor.cpp:840-843) and Home
      # Manager declares that target BindsTo graphical-session.target — and it
      # is what pulls in wayle, cliphist and the polkit agent, all of which are
      # WantedBy that target and would otherwise never start.

      # The generated hyprland.lua ends with this. `require` resolves against
      # the directory of the config file (the Lua config manager prepends
      # `<config dir>/?.lua` to package.path, src/config/lua/ConfigManager.cpp
      # :517-528), so it finds config.lua next to it. A reload re-executes it
      # because reload() clears package.loaded for every non-stdlib module
      # first (same file, :620) — verified, and the reason live editing works.
      extraConfig = ''require("config")'';
    };

    xdg.configFile = {
      # Real files in this repo, symlinked out of the store, so tuning the
      # compositor is an edit + `hyprctl reload` rather than a rebuild. Same
      # trade as niri's config.kdl: a host without the repo checked out gets a
      # dangling link and Hyprland's own error, not a failed evaluation.
      "hypr/config.lua".source =
        config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/Desktop/Code/nixos-config/modules/home/gui/hyprland/config.lua";
      "hypr/binds.lua".source =
        config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/Desktop/Code/nixos-config/modules/home/gui/hyprland/binds.lua";

      # Stable name for the compositor to point swaybg at; a literal store path
      # inside config.lua would go stale on every nixpkgs bump.
      "hypr/wallpaper.png".source = wallpaper;

      # Same reason as niri.nix: the network indicator is in the bar, and the
      # applet's own lock+bars icon was a second one next to it.
      "autostart/nm-applet.desktop".text = ''
        [Desktop Entry]
        Type=Application
        Name=NetworkManager Applet
        Exec=nm-applet
        Hidden=true
      '';
    };

    # ── Launcher ──────────────────────────────────────────────────────────
    # Identical to niri.nix — fuzzel is compositor-neutral and the palette is
    # the same Catppuccin Mocha. `dpi-aware = no` because this panel runs at
    # 1.25 and `auto` only honours scaling when every output is at 1.
    programs.fuzzel = {
      enable = true;
      settings =
        let
          mocha = {
            base = "1e1e2e";
            surface0 = "313244";
            overlay0 = "6c7086";
            text = "cdd6f4";
            blue = "89b4fa";
            yellow = "f9e2af";
          };
        in
        {
          main = {
            font = "Fira Code:size=11";
            prompt = "❯ ";
            dpi-aware = "no";
            lines = 12;
            width = 40;
            horizontal-pad = 24;
            vertical-pad = 16;
            inner-pad = 8;
            layer = "overlay";
          };
          colors = {
            background = "${mocha.base}e6";
            text = "${mocha.text}ff";
            prompt = "${mocha.blue}ff";
            input = "${mocha.text}ff";
            placeholder = "${mocha.overlay0}ff";
            match = "${mocha.yellow}ff";
            selection = "${mocha.surface0}ff";
            selection-text = "${mocha.text}ff";
            selection-match = "${mocha.yellow}ff";
            counter = "${mocha.overlay0}ff";
            border = "${mocha.blue}ff";
          };
          border = {
            width = 2;
            radius = 12;
          };
        };
    };

    # ── Bar ───────────────────────────────────────────────────────────────
    # Wayle: a GTK4 shell that draws the bar, the OSD, the notification popups
    # and the tray from one process. It replaces THREE things at once — waybar,
    # swayosd and swaync — because it takes over the D-Bus names those used:
    # org.freedesktop.Notifications (verified: with swaync still running wayle
    # logs "cannot acquire D-Bus name 'org.freedesktop.Notifications'" and the
    # notification service stays dead) and org.kde.StatusNotifierWatcher (the
    # tray). That is why `services.swaync` and `services.swayosd` are gone from
    # this file, not merely disabled: neither can start beside it.
    #
    # Its own OSD covers volume AND brightness, including changes made by
    # something else: `wpctl set-volume` and `brightnessctl set` both pop the
    # wayle OSD (verified on this box), which is why the bindings no longer go
    # through swayosd-client. That is also why there is no `services.swayosd`.
    #
    # A store file, unlike the compositor's config: `wayle config set` and the
    # wayle-settings GUI write ~/.config/wayle/runtime.toml, which is read on
    # top of this one, so live tuning never needs this file to be writable.
    xdg.configFile."wayle/config.toml".text = ''
      # Catppuccin Mocha, the same palette as fuzzel/hyprlock/wlogout above and
      # the niri session. wayle derives every module colour from these ten, so
      # they are the whole theme -- there is no stylesheet to keep in sync.
      [styling.palette]
      bg = "#1e1e2e"
      surface = "#313244"
      elevated = "#45475a"
      fg = "#cdd6f4"
      fg-muted = "#a6adc8"
      primary = "#89b4fa"
      red = "#f38ba8"
      yellow = "#f9e2af"
      green = "#a6e3a1"
      blue = "#89b4fa"

      [general]
      # Not the defaults (Inter / JetBrains Mono): neither is installed, and a
      # missing family renders the bar in whatever fontconfig picks.
      font-sans = "Noto Sans"
      font-mono = "Fira Code"

      [bar]
      location = "top"
      background-opacity = 94

      # Matches the waybar layout this replaces. Not reproduced: waybar's
      # systemd-failed-units, privacy (mic/screenshare in use) and Caps Lock
      # modules -- wayle has no equivalent for the first two and no lock-state
      # module at all. idle-inhibit is wayle's own coffee-cup equivalent.
      [[bar.layout]]
      monitor = "*"
      left = ["hyprland-workspaces", "window-title", "media"]
      center = ["clock"]
      right = ["custom-kernel-pending", "notifications", "systray", "network", "bluetooth", "volume", "brightness", "idle-inhibit", "battery"]

      # Left at wayle's default of 0 = show only the focused and occupied
      # workspaces. A fixed count of 9 (one per bind) was tried first and
      # reverted: it paints empty placeholders across a third of the bar.
      #
      # app-icons-show puts each workspace's running apps in its button, so
      # the bar answers "where is that window" without a title. Icons come
      # from wayle's built-in class map (kitty, firefox, chromium, ...); an
      # unmapped app falls back to `app-icons-fallback` rather than vanishing.
      [modules.hyprland-workspaces]
      app-icons-show = true
      divider = "·"

      [modules.clock]
      format = "%H:%M"

      # Icon only, both of them: the SSID and the bluetooth device name are
      # longer than everything else on the bar put together, and both are in
      # their dropdown anyway.
      [modules.network]
      label-show = false

      [modules.bluetooth]
      label-show = false

      # wayle truncates rather than scrolling, so the label is one line and
      # ends in an ellipsis; the marquee script this replaces is gone.
      [modules.media]
      format = "{{ status_icon }} {{ title }}"

      # The bell: left click opens the notification list (the dropdown is the
      # only door -- wayle has no CLI to open one), right click toggles DND.
      # Icon only: the label is a raw count that reads "00" on a clean bar, and
      # the icon already carries the state -- bell, bell-dot for unread,
      # bell-off for DND.
      [modules.notifications]
      label-show = false
      right-click = "wayle notify dnd"


      # "The running system is not the one the profile will boot". Same test,
      # same script as before (hyprland/kernel-pending.py), as a wayle custom
      # module: it prints nothing at all when no reboot is due, and
      # hide-if-empty then takes the module out of the bar entirely.
      [[modules.custom]]
      id = "kernel-pending"
      command = "${kernel-pending}/bin/kernel-pending"
      interval-ms = 60000
      format = "{{ text }}"
      icon-name = "ld-refresh-symbolic"
      hide-if-empty = true

      # swaybg draws the wallpaper from config.lua's start hook; wayle's own
      # engine would spawn awww and stack a second wallpaper on top of it.
      [wallpaper]
      engine-enabled = false
    '';

    # The shell is one foreground process, so systemd runs it directly -- there
    # is no `wayle panel start` daemon layered on top.
    #
    # Bound to hyprland-session.target rather than wayle's own default of
    # graphical-session.target: that target is active in ANY graphical session
    # on this host, including niri, where a second shell would come up beside
    # noctalia. Same reason and same fix as the waybar unit this replaces.
    #
    # No X-Restart-Triggers for the config above: wayle watches config.toml
    # itself and recompiles on write, so an edit lands without a restart.
    systemd.user.services.wayle = {
      Unit = {
        Description = "Wayle desktop shell";
        PartOf = [ "hyprland-session.target" ];
        After = [ "hyprland-session.target" ];
      };
      Service = {
        ExecStart = "${lib.getExe pkgs.wayle} shell";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = [ "hyprland-session.target" ];
    };

    # ── Session programs ──────────────────────────────────────────────────
    home.packages = with pkgs; [
      swaybg # draws the wallpaper; Hyprland renders no background of its own
      pavucontrol # full mixer, for what the audio dropdown does not reach
      libnotify # notify-send, for testing notifications
      brightnessctl # backlight device the bar's brightness module drives
      playerctl # XF86Audio* transport keys
      grim
      slurp
      satty
      hypr-dpms # the idle daemon's blank/unblank, see the let-block above
      hypr-keys # `hypr-keys`; also Mod+G. See the let-block above.
      wayle # bar, OSD and notifications; `wayle` CLI drives them from binds.lua
    ];

    # ── Session services ──────────────────────────────────────────────────
    # polkit-gnome rather than hyprpolkitagent: the plain GTK agent does not drag
    # in a Qt stack. Without an agent, every auth_admin prompt (formatting a
    # disk, most NetworkManager edits) is dropped with no dialog at all.
    services.polkit-gnome.enable = true;

    # Idle handling, as a systemd service bound to hyprland-session.target — so
    # it is lifecycle-managed instead of being spawned by a start hook, and
    # `systemctl --user restart hypridle` picks up edits without a reload.
    #
    # Why hypridle and not swayidle (which the niri session uses): swayidle's -w
    # waitpid()s the command it ran (main.c:173), which stalls its whole event
    # loop — that is why niri's config had to give up -w and why a later timeout
    # there fires late. hypridle spawns with runAsync()
    # (src/core/Hypridle.cpp:287-295), so a slow lock command cannot delay the
    # blank that follows it. It also has first-class before/after sleep hooks
    # rather than one `before-sleep` slot.
    #
    # The commands are `${hypr-dpms}/bin/hypr-dpms`, never bare `hypr-dpms`
    # and never `hyprctl dispatch dpms off`. The absolute path because a systemd
    # user service gets its own PATH and home-manager packages are not
    # guaranteed on it; the script itself is explained in the let-block above.
    services.hypridle = {
      enable = true;
      settings = {
        general = {
          lock_cmd = "hyprlock";
          # The panel is already dark when this runs; making sure DPMS is off
          # too stops the backlight from coming back on resume before the lock
          # screen repaints.
          before_sleep_cmd = "${hypr-dpms}/bin/hypr-dpms off";
          after_sleep_cmd = "${hypr-dpms}/bin/hypr-dpms on";
          # Let a Playing video suppress the idle timeout. Without this a film
          # locks itself 5 minutes in, which reads as a bug to anyone who has
          # not memorised their daemon config.
          ignore_dbus_inhibit = false;
        };

        listener = [
          {
            timeout = 300;
            on-timeout = "hyprlock";
          }
          {
            timeout = 600;
            on-timeout = "${hypr-dpms}/bin/hypr-dpms off";
            on-resume = "${hypr-dpms}/bin/hypr-dpms on";
          }
        ];
      };
    };

    services.cliphist = {
      enable = true;
      allowImages = true;
    };

    # ── Locker ────────────────────────────────────────────────────────────
    # hyprlock is a general ext-session-lock-v1 client, which Hyprland serves.
    # It needs /etc/pam.d/hyprlock to authenticate — declared in
    # profiles/desktops/hyprland.nix, because the NixOS Hyprland module only
    # ships a pam.d entry for *swaylock*. Without it every password is rejected
    # and the lock screen is a soft lockout.
    programs.hyprlock.enable = true;
    programs.hyprlock.settings = {
      general = {
        hide_cursor = true;
        grace = 0;
      };

      background = [
        {
          monitor = "";
          path = "screenshot";
          blur_passes = 3;
          blur_size = 8;
          noise = 0.05;
          contrast = 0.9;
          brightness = 0.7;
          vibrancy = 0.2;
        }
      ];

      input-field = [
        {
          monitor = "";
          size = "280, 52";
          outline_thickness = 2;
          dots_size = 0.25;
          dots_spacing = 0.35;
          dots_center = true;
          rounding = 12;
          fade_on_empty = false;
          outer_color = "rgb(137, 180, 250)";
          inner_color = "rgb(49, 50, 68)";
          font_color = "rgb(205, 214, 244)";
          placeholder_text = ''<span foreground="##6c7086">Password</span>'';
          fail_text = ''<span foreground="##f38ba8">$FAIL</span>'';
          capslock_color = "rgb(249, 226, 175)";
        }
      ];

      label = [
        {
          monitor = "";
          text = "$TIME";
          font_size = 64;
          font_family = "monospace";
          color = "rgb(205, 214, 244)";
          position = "0, 220";
        }
        {
          monitor = "";
          text = ''cmd[update:60000] date +"%A, %d %B"'';
          font_size = 18;
          font_family = "monospace";
          color = "rgb(166, 173, 200)";
          position = "0, 160";
        }
      ];
    };

    # ── Power menu ────────────────────────────────────────────────────────
    # wlogout runs each action through `system()` (its main.c:763), i.e. sh -c,
    # so the parentheses in `hl.dsp.exit()` must be single-quoted or the shell
    # rejects the line before hyprctl ever sees it.
    programs.wlogout = {
      enable = true;

      layout = [
        {
          label = "lock";
          action = "hyprlock";
          text = "Lock";
          keybind = "l";
        }
        {
          label = "logout";
          action = "hyprctl dispatch 'hl.dsp.exit()'";
          text = "Logout";
          keybind = "e";
        }
        {
          label = "suspend";
          action = "systemctl suspend";
          text = "Suspend";
          keybind = "u";
        }
        {
          label = "hibernate";
          action = "systemctl hibernate";
          text = "Hibernate";
          keybind = "h";
        }
        {
          label = "reboot";
          action = "systemctl reboot";
          text = "Reboot";
          keybind = "r";
        }
        {
          label = "shutdown";
          action = "systemctl poweroff";
          text = "Shutdown";
          keybind = "s";
        }
      ];

      # Same palette and icon layout as niri.nix.
      style = ''
        * {
          background: transparent;
          border: none;
          font-family: "Noto Sans", sans-serif;
        }

        window {
          background: rgba(30, 30, 46, 0.88);
        }

        button {
          background: rgba(49, 50, 68, 0.9);
          color: #cdd6f4;
          border-radius: 16px;
          margin: 12px;
          font-size: 18px;
          background-repeat: no-repeat;
          background-position: center 32%;
          background-size: 64px 64px;
          padding-top: 96px;
        }

        button:focus,
        button:hover {
          background-color: rgba(69, 71, 90, 0.95);
          color: #89b4fa;
          outline: 2px solid #89b4fa;
        }

        label {
          font-size: 15px;
          margin-top: 8px;
        }

        ${lib.concatStrings (
          lib.mapAttrsToList
            (name: icon: ''
              #${name} {
                background-image: url("${pkgs.wlogout}/share/wlogout/icons/${icon}.png");
              }
            '')
            {
              lock = "lock";
              logout = "logout";
              suspend = "suspend";
              hibernate = "hibernate";
              reboot = "reboot";
              shutdown = "shutdown";
            }
        )}

        #shutdown label,
        #reboot label {
          color: #f38ba8;
        }
      '';
    };

    # ── Cursor ────────────────────────────────────────────────────────────
    # adwaita-icon-theme is already in the closure (it comes with GTK) and ships
    # a full cursors tree; XCURSOR_SIZE in config.lua matches `size` here.
    home.pointerCursor = {
      enable = true;
      name = "Adwaita";
      package = pkgs.adwaita-icon-theme;
      size = 24;
    };

    # ── Default applications ──────────────────────────────────────────────
    # kitty's helper declares inode/directory, so without this a double-clicked
    # folder in any GTK app opens a terminal listing instead of Thunar.
    xdg.mimeApps = {
      enable = true;
      defaultApplications = {
        "inode/directory" = "thunar.desktop";
      };
    };
  };
}
