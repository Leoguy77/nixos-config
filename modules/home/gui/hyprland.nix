# Hyprland session: compositor config, bar, launcher, locker.
#
# The HOME half of profiles/desktops/hyprland.nix, and the sibling of niri.nix —
# same session stack (fuzzel, swaync, swayosd, cliphist, hyprlock, wlogout),
# different compositor and a different bar. Read that file for the reasoning
# behind the shared parts; this one only explains what is Hyprland-specific.
#
# The BAR differs from niri on purpose: niri runs noctalia, this runs waybar,
# because they are not interchangeable in practice — noctalia brings a whole
# shell (control centre, launcher, session menu) and this session already has
# fuzzel, swaync and wlogout for those roles, so its panels were either disabled
# in noctalia.toml or duplicating a working tool. Waybar is a bar and nothing
# else, which is the shape this session actually wants.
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

  # Nerd Font glyphs for the bar. Written with a JSON escape rather than a Nix
  # one: Nix has no `\uXXXX` escape (its only escapes are \n, \r,
  # \t, \\, \" and \$), and an unknown escape silently drops the backslash —
  # so `"\uf1eb"` becomes the literal five characters `uf1eb` and waybar renders
  # nothing instead of a wifi icon. That is exactly what the first build of this
  # bar produced (`"format": "uf1eb …"` in the generated config.json), which is
  # why every glyph below goes through glyph, whose string is parsed as JSON
  # where `\uXXXX` does mean what it looks like.
  #
  # shortcut: JSON \u escapes stop at U+FFFF, so this cannot express a
  # astral-plane icon. All the codepoints used here are in the BMP private use
  # area (F000-FFFF); add a surrogate-pair helper if that ever stops being true.
  glyph = c: builtins.fromJSON "\"\\u${c}\"";

  wifi = glyph "f1eb";
  ethernet = glyph "f0e8";
  wifi-off = glyph "f05e";
  bluetooth = glyph "f293";
  bluetooth-off = glyph "f00d";
  volume-low = glyph "f027";
  volume-mute = glyph "f026";
  volume-high = glyph "f028";
  microphone = glyph "f130";
  brightness = glyph "f185";
  battery-icons = map glyph [
    "f244"
    "f243"
    "f242"
    "f241"
    "f240"
  ];
  charge = glyph "f0e7";
  plugged = glyph "f1e6";
  refresh = glyph "f021";
  # Media, lock and notice glyphs. Codepoints checked against
  # nerd-fonts.symbols-only, same as the ones above. The play/pause glyphs live
  # in nowplaying.py instead -- that script builds its own text, so a Nix
  # interpolation never reaches it.
  locked = glyph "f023";
  failed = glyph "f071";
  coffee = glyph "f0f4";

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
  # because waybar has no plugin API -- a `custom` module is the equivalent.
  #
  # Prints waybar's `return-type: json` with empty text when the booted system
  # matches the profile, and `hide-empty-text` below then removes the module,
  # so it costs nothing until a reboot is actually due.
  kernel-pending = pkgs.writeShellScriptBin "kernel-pending" ''
    exec ${pkgs.python3}/bin/python3 ${./hyprland/kernel-pending.py}
  '';

  # Scrolling now-playing label. waybar's own `mpris` module truncates long
  # titles and has no marquee option, so the scrolling is done by a script that
  # streams JSON to a `custom` module instead. playerctl is put on PATH here
  # rather than relying on the session PATH, since the script shells out to it.
  nowplaying = pkgs.writeShellScriptBin "nowplaying" ''
    export PATH="${pkgs.playerctl}/bin:$PATH"
    exec ${pkgs.python3}/bin/python3 ${./hyprland/nowplaying.py}
  '';

  # Notification bell. swaync is already the notification daemon here, so this
  # only reads its state -- `swaync-client -s` streams count and dnd together,
  # which is what makes the DND state showable at all (`-swb` carries no DND).
  # Put on PATH for the same reason as playerctl above: the script shells out.
  notifications = pkgs.writeShellScriptBin "notifications" ''
    export PATH="${pkgs.swaynotificationcenter}/bin:$PATH"
    exec ${pkgs.python3}/bin/python3 ${./hyprland/notifications.py}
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
      # is what pulls in swaync, swayosd, cliphist and the polkit agent, all of
      # which are WantedBy that target and would otherwise never start.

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
    # waybar, one bar, deliberately small to start: workspaces, the focused
    # window, a clock, the tray, and the five status modules this laptop
    # actually has hardware for (wifi, bluetooth, audio, backlight, battery).
    # Everything else — media, CPU/memory/disk, OSD bridges, submap indicator,
    # a second bar for a second monitor — is a later addition once this one has
    # been seen running.
    #
    # `settings` is an ATTRSET with one key, not a list: the module does
    # `lib.attrValues` on it, so one attribute is one bar. Two keys would be two
    # stacked bars, which is the trap here.
    #
    # `systemd.targets` is set to hyprland-session.target rather than left at its
    # default of graphical-session.target, which would start waybar in ANY
    # graphical session on this host — including the niri one, where it would be
    # a second bar next to noctalia. hyprland-session.target is created by the
    # Home Manager Hyprland module (wayland.windowManager.hyprland.systemd.enable,
    # default true) and BindsTo graphical-session.target, so binding here both
    # scopes it to Hyprland and tears it down when the session ends.
    #
    # The generated unit keeps `WantedBy=tray.target` and `PartOf=tray.target`
    # as well — the module adds both unconditionally
    # (modules/programs/waybar.nix:351,367) and exposes no option to drop them.
    #
    # That is a latent cross-session leak, not a cosmetic one: tray.target has no
    # [Install] section so nothing starts it today, but any service that Requires
    # it — blueman-applet, flameshot, cbatticon, and several others all do —
    # would start tray.target, which would drag THIS waybar up in the niri
    # session too, next to noctalia. The override below is what closes it.
    #
    # No exec_cmd for waybar in config.lua: systemd owns it, so a restart is
    # `systemctl --user restart waybar` and an edit to this file reloads it
    # through X-Restart-Triggers. Launching it from the compositor as well would
    # give two instances fighting over one bar.
    programs.waybar = {
      enable = true;
      systemd.enable = true;
      systemd.targets = [ "hyprland-session.target" ];

      settings.main = {
        name = "main";
        layer = "top";
        position = "top";
        height = 32;
        spacing = 6;

        modules-left = [
          "hyprland/workspaces"
          "hyprland/window"
        ];
        modules-center = [ "clock" ];
        modules-right = [
          "custom/kernel-pending"
          "group/indicators"
          "custom/notifications"
          "tray"
          "network"
          "bluetooth"
          "pulseaudio"
          "backlight"
          "systemd-failed-units"
          "idle_inhibitor"
          "battery"
        ];

        # Three modules that are only ever interesting while something is
        # happening: a player is running, a microphone or the screen is being
        # captured, or a keyboard lock is on. Each hides itself when idle, and
        # a group whose children are all empty takes no space at all (verified:
        # the group's own box vanishes rather than collapsing to an empty pill),
        # so the bar is unchanged when nothing is going on.
        "group/indicators" = {
          orientation = "horizontal";
          modules = [
            "custom/nowplaying"
            "privacy"
            "keyboard-state"
          ];
        };

        # Prints one JSON line per tick, so there is deliberately no `interval`
        # -- that tells waybar the script loops itself and to read its stdout
        # continuously. Empty text while nothing plays, and `hide-empty-text`
        # then drops it from the group.
        "custom/nowplaying" = {
          exec = "${nowplaying}/bin/nowplaying";
          "exec-on-event" = false;
          return-type = "json";
          "hide-empty-text" = true;
          # No `max-length` here on purpose: the script already windows the label
          # to 40 columns, and waybar's max-length appends a permanent ellipsis
          # to the scrolling text instead of passing it through.
          on-click = "playerctl play-pause";
          on-click-right = "playerctl next";
          "on-click-middle" = "playerctl previous";
        };

        # Prints one JSON line whenever swaync's state changes, so like
        # custom/nowplaying there is deliberately no `interval`. Always shown,
        # even with nothing pending: it is the only control for Do Not
        # Disturb, so hiding it at zero notifications would leave no way to
        # switch DND on again once it is off.
        "custom/notifications" = {
          exec = "${notifications}/bin/notifications";
          "exec-on-event" = false;
          return-type = "json";
          on-click = "swaync-client -t";
          on-click-right = "swaync-client -d";
        };

        # Reads the PipeWire registry directly (the binary links libpipewire),
        # so this needs no portal and no daemon of its own. Icons are GTK icon
        # names, and the microphone one only appears while a capture stream is
        # actually running -- checked against a live `pw-record`.
        privacy = {
          "icon-size" = 13;
          "icon-spacing" = 6;
          "transition-duration" = 250;
          modules = [
            {
              type = "audio-in";
            }
            {
              type = "screenshare";
            }
          ];
        };

        # Caps Lock only. NumLock is on for most people most of the time, so a
        # padlock for it would be a permanent mark; Caps Lock is the one that
        # actually surprises you (a password silently typed in the wrong case).
        "keyboard-state" = {
          capslock = true;
          format = "{icon}";
          "format-icons" = {
            capslock = {
              inherit locked;
              unlocked = "";
            };
          };
        };

        # Hides itself on `hide-on-ok` (default true), so a healthy system shows
        # nothing. Failed units mean the last boot is degraded -- worth an amber
        # mark in the bar, and the tooltip names them.
        "systemd-failed-units" = {
          format = "${failed}  {nr_failed}";
        };

        # Presentation mode. Two glyphs are deliberately the same cup: the state
        # is carried by colour (dim = off, amber = on) rather than by swapping
        # icons, so the module stays one glyph wide. `start-activated` is left
        # off -- inheriting a permanent idle inhibit from the config would defeat
        # the lock screen.
        idle_inhibitor = {
          format = "{icon}";
          "format-icons" = {
            activated = coffee;
            deactivated = coffee;
          };
          "tooltip-format-activated" =
            "<b>Presentation mode</b>\n<span color='#6c7086'>Idle inhibited</span>";
          "tooltip-format-deactivated" = "<b>Presentation mode</b>\n<span color='#6c7086'>Idle active</span>";
        };

        # Plain numbers, not icons: every workspace glyph set needs a font that
        # actually has the codepoint, and `{id}` renders in any font. The
        # active/occupied distinction is done in CSS through the classes the
        # module already sets (.active, .empty, .persistent, .urgent,
        # .special), which is also why no format-icons map is needed yet.
        "hyprland/workspaces" = {
          format = "{id}";
          on-click = "activate";
          all-outputs = true;
          # The bar shows a bare number; the tooltip names the workspace and
          # lists its windows. `default` covers every id and `empty` overrides
          # it for workspaces with no windows, since an empty `{windows}` would
          # leave a blank line.
          #
          # The window list only exists once `window-rewrite` is set: the
          # module returns early from populateWindowRewriteConfig when that key
          # is missing (workspaces.cpp:799), so `window-rewrite-default` alone
          # is silently ignored and `{windows}` stays empty. One catch-all rule
          # is enough; `?` is what an unmatched window would otherwise print.
          "window-rewrite" = {
            "class<.*>" = "{class}";
          };
          tooltips = {
            default = "<b>Workspace {id}</b>\n<span color='#6c7086'>{windows}</span>";
            empty = "<b>Workspace {id}</b>\n<span color='#6c7086'>empty</span>";
          };

          # Nine, because binds.lua binds 1-9. Without this the bar shows only
          # workspaces that exist, so it would grow and shrink as windows come
          # and go — a moving target under the mouse.
          "persistent-workspaces" = {
            "*" = 9;
          };
        };

        "hyprland/window" = {
          format = "{title}";
          max-length = 70;
          separate-outputs = false;
          # The bar clips the title, so the tooltip is the only place the full
          # one is readable. Without this it falls back to the formatted label,
          # i.e. the clipped text again.
          tooltip-format = "<b>{title}</b>\n<span color='#6c7086'>{class}</span>";
        };

        clock = {
          format = "{:%H:%M}";
          # The calendar already marks today and dims the other weeks; the
          # header just names the month being shown.
          tooltip-format = "<b>{:%A, %d %B}</b>\n<tt>{calendar}</tt>";
          calendar = {
            mode = "month";
            mode-mon-col = 3;
            weeks-pos = "right";
            on-scroll = 1;
            format = {
              months = "<span color='#cba6f7'><b>{}</b></span>";
              days = "<span color='#cdd6f4'>{}</span>";
              weeks = "<span color='#6c7086'><b>{}</b></span>";
              weekdays = "<span color='#f9e2af'><b>{}</b></span>";
              today = "<span color='#1e1e2e' background='#89b4fa'><b>{}</b></span>";
            };
          };
        };

        tray = {
          spacing = 8;
        };

        # "The running system is not the one the profile will boot" -- the same
        # warning the niri bar shows, and it matters for the same reason: a
        # generation switched while this laptop is hibernating turns the next
        # resume into a cold boot with the session lost, because a hibernation
        # image only restores under the kernel that wrote it.
        #
        # 60s, not a signal: the profile moves during `nixos-rebuild switch`,
        # which restarts waybar anyway, but `nixos-rebuild boot` moves it with
        # no restart involved. One readlink call a minute is not worth a
        # smarter trigger.
        "custom/kernel-pending" = {
          exec = "${kernel-pending}/bin/kernel-pending";
          exec-on-event = false;
          return-type = "json";
          interval = 60;
          # Empty text takes the module out of the bar entirely, so the warning
          # only occupies space while it is true.
          "hide-empty-text" = true;
          format = "${refresh}  {text}";
          tooltip = true;
        };

        # The four states waybar can report (src/modules/network.cpp:352-363):
        # disabled, disconnected, linked (an interface is up but has no
        # address), ethernet, wifi. Icons are Nerd Font codepoints confirmed
        # present in nerd-fonts.symbols-only.
        network = {
          # Icon only. The SSID is longer than everything else on the bar put
          # together and you already know which network you are on; it is in
          # the tooltip for the once a month the name actually matters.
          format-wifi = wifi;
          format-ethernet = "${ethernet}  {ifname}";
          format-linked = "${ethernet}  {ifname}";
          format-disconnected = wifi-off;
          tooltip-format = "<b>{essid}</b>\n<span color='#89dceb'>{ipaddr}/{cidr}</span>\n<span color='#6c7086'>{ifname} · {signalStrength}% · {linkSpeed}</span>";
          "tooltip-format-ethernet" =
            "<b>{ifname}</b>\n<span color='#89dceb'>{ipaddr}/{cidr}</span>\n<span color='#6c7086'>{linkSpeed}</span>";
          "tooltip-format-disconnected" =
            "<b>Disconnected</b>\n<span color='#6c7086'>Click to open the connection editor</span>";
          on-click = "nm-connection-editor";
        };

        bluetooth = {
          format = bluetooth;
          format-disabled = bluetooth-off;
          format-off = bluetooth-off;
          format-connected = "${bluetooth}  {device_alias}";
          tooltip-format = "<b>{controller_alias}</b>\n<span color='#6c7086'>{num_connections} connected</span>";
        };

        # Scroll goes through swayosd-client, like the keyboard media keys, so
        # there is exactly one volume path and one OSD. Calling pactl directly
        # here would move the volume without drawing anything.
        pulseaudio = {
          format = "{icon}  {volume}%";
          format-muted = "${volume-mute}  muted";
          format-source = "${microphone}  {volume}%";
          format-icons = {
            default = [
              volume-low
              volume-mute
              volume-high
            ];
          };
          scroll-step = 2;
          tooltip-format = "<b>{volume}%</b>\n<span color='#6c7086'>{desc}</span>";
          on-click = "pavucontrol";
          on-scroll-up = "swayosd-client --output-volume raise";
          on-scroll-down = "swayosd-client --output-volume lower";
        };

        backlight = {
          format = "${brightness}  {percent}%";
          tooltip = false;
          on-scroll-up = "swayosd-client --brightness raise";
          on-scroll-down = "swayosd-client --brightness lower";
        };

        battery = {
          states = {
            warning = 30;
            critical = 15;
          };
          format = "{icon}  {capacity}%";
          format-charging = "${charge}  {capacity}%";
          format-plugged = "${plugged}  {capacity}%";
          format-full = "${plugged}  {capacity}%";
          format-icons = battery-icons;
          tooltip-format = "<b>{capacity}%</b>  <span color='#a6adc8'>{time}</span>\n<span color='#6c7086'>drawing {power:.1f} W</span>";
        };
      };

      # Catppuccin Mocha, the same palette as fuzzel/swaync/wlogout/hyprlock in
      # this file and in config.lua. `window#waybar` is the right selector: the
      # bar sets its GTK widget name from `name` above (src/bar.cpp:187), and
      # both the config `name` and the position become CSS classes on it
      # (:190-198), which is why `#main` would also work.
      style = ''
        * {
          font-family: "Fira Code", "Symbols Nerd Font", monospace;
          font-size: 13px;
          min-height: 0;
          border: none;
          border-radius: 0;
        }

        window#waybar {
          background: rgba(30, 30, 46, 0.94);
          color: #cdd6f4;
          border-bottom: 1px solid rgba(137, 180, 250, 0.16);
        }

        .modules-left,
        .modules-center,
        .modules-right {
          padding: 0 8px;
        }

        /* Workspaces: dim for empty, bright for the one in use, and a dot for
           any workspace that exists but is not focused. The module sets
           .active / .empty / .persistent / .urgent / .special itself. */
        #workspaces button {
          padding: 0 8px;
          margin: 4px 2px;
          border-radius: 8px;
          color: #6c7086;
          background: transparent;
        }

        #workspaces button:hover {
          background: rgba(69, 71, 90, 0.7);
          color: #cdd6f4;
        }

        #workspaces button.empty {
          color: #45475a;
        }

        #workspaces button.active {
          color: #1e1e2e;
          background: #89b4fa;
        }

        #workspaces button.urgent {
          color: #1e1e2e;
          background: #f38ba8;
        }

        /* Special (scratchpad) shows a ring rather than filling, so a visible
           scratchpad does not read as a tenth workspace. */
        #workspaces button.special {
          color: #cba6f7;
          box-shadow: inset 0 0 0 1px #cba6f7;
        }

        #window {
          color: #a6adc8;
          padding: 0 10px;
        }

        #clock {
          color: #f9e2af;
          font-weight: bold;
          padding: 0 10px;
        }

        #custom-kernel-pending,
        #network,
        #bluetooth,
        #pulseaudio,
        #backlight,
        #systemd-failed-units,
        #idle_inhibitor,
        #custom-nowplaying,
        #privacy,
        #battery,
        #tray {
          padding: 0 8px;
          margin: 4px 2px;
          border-radius: 8px;
          background: rgba(49, 50, 68, 0.55);
        }

        /* A switched generation whose kernel differs from the one in memory.
           Amber, the same colour the battery module uses for a warning, because
           both mean "act before the next suspend". */
        #custom-kernel-pending.pending {
          color: #f9e2af;
          background: rgba(249, 226, 175, 0.16);
        }

        #network.disconnected {
          color: #f38ba8;
        }

        #custom-nowplaying {
          color: #89dceb;
        }

        #custom-nowplaying.paused {
          color: #6c7086;
        }

        /* A waiting notification is information, not a warning: the accent
           blue the bar already uses for the active workspace. */
        #custom-notifications.waiting {
          color: #89b4fa;
        }

        /* DND is a mode you left switched on and may have forgotten about, so
           it reads as muted rather than as a count. */
        #custom-notifications.dnd {
          color: #6c7086;
        }

        /* An idle bell has to be findable without competing with the modules
           that carry a live value. */
        #custom-notifications.quiet {
          color: #6c7086;
        }

        /* Anything watching the microphone or the screen. Amber rather than red:
           it is a disclosure, not a fault. */
        #privacy {
          color: #f9e2af;
          background: rgba(249, 226, 175, 0.16);
        }

        /* No background and no padding, unlike the modules above: an unlocked
           keyboard renders an empty label but keeps its own elements, so a
           padded box here would show as an empty pill. Bare text vanishes
           completely. */
        #keyboard-state {
          color: #f9e2af;
          padding: 0;
          margin: 0 4px;
          background: transparent;
        }

        #systemd-failed-units {
          color: #f38ba8;
          background: rgba(243, 139, 168, 0.16);
        }

        /* One glyph, two meanings: amber while the idle daemon is held off, and
           dimmed to the same grey as an off bluetooth radio the rest of the
           time so it does not read as an active indicator. */
        #idle_inhibitor.deactivated {
          color: #45475a;
          background: rgba(49, 50, 68, 0.55);
        }

        #idle_inhibitor.activated {
          color: #f9e2af;
          background: rgba(249, 226, 175, 0.16);
        }

        #bluetooth.off,
        #bluetooth.disabled {
          color: #6c7086;
        }

        #bluetooth.connected {
          color: #89dceb;
        }

        #pulseaudio.muted {
          color: #f38ba8;
        }

        #battery.warning:not(.charging) {
          color: #f9e2af;
        }

        #battery.critical:not(.charging) {
          color: #f38ba8;
        }

        #battery.charging,
        #battery.plugged {
          color: #a6e3a1;
        }

        #tray > .passive {
          -gtk-icon-effect: dim;
        }

        #tray > .needs-attention {
          -gtk-icon-effect: highlight;
          background: rgba(243, 139, 168, 0.35);
        }

        /* Tooltips are GTK popup windows, not part of the bar, but waybar
           registers its CSS provider for the whole screen
           (src/client.cpp:274), so these selectors reach them. Without this
           block every tooltip is GTK's default: a flat black box with tight
           3px padding and no border. */
        tooltip {
          background: rgba(24, 24, 37, 0.98);
          border: 1px solid rgba(137, 180, 250, 0.45);
          border-radius: 10px;
        }

        tooltip label {
          color: #cdd6f4;
          padding: 8px 12px;
        }

        /* First line of every module tooltip is bold; keeping it the accent
           colour means the eye lands on the value, not the label. */
        tooltip label b {
          color: #89b4fa;
        }
      '';
    };

    # Strip the hardcoded tray.target from the waybar unit. Sibling of
    # programs.waybar above, not a child of it: programs.waybar.systemd is a
    # closed option set (enable / targets / enableInspect / enableDebug), so a
    # service definition there is rejected at eval time.
    #
    # `mkForce` is required, not `mkDefault` and not a plain list: these are
    # list-typed options, so any ordinary definition CONCATENATES with the
    # module's value and tray.target would still be in the unit. Force replaces
    # the list outright. `After` needs no override — the module already sets it
    # from systemd.targets.
    systemd.user.services.waybar = {
      Unit.PartOf = lib.mkForce [ "hyprland-session.target" ];
      Install.WantedBy = lib.mkForce [ "hyprland-session.target" ];
    };

    # ── Session programs ──────────────────────────────────────────────────
    home.packages = with pkgs; [
      swaybg # draws the wallpaper; Hyprland renders no background of its own
      pavucontrol # full mixer, opened from the bar's volume right-click
      libnotify # notify-send, for testing notifications
      brightnessctl # backlight device swayosd-client drives on this box
      playerctl # XF86Audio* transport keys
      grim
      slurp
      satty
      hypr-dpms # the idle daemon's blank/unblank, see the let-block above
      hypr-keys # `hypr-keys`; also Mod+G. See the let-block above.
    ];

    # ── Session services ──────────────────────────────────────────────────
    # polkit-gnome rather than hyprpolkitagent: the plain GTK agent does not drag
    # in a Qt stack. Without an agent, every auth_admin prompt (formatting a
    # disk, most NetworkManager edits) is dropped with no dialog at all.
    services.polkit-gnome.enable = true;

    services.swayosd.enable = true;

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

    # swaync owns org.freedesktop.Notifications. Nothing else in this session
    # claims that bus name, so there is no daemon race to guard against.
    services.swaync = {
      enable = true;
      settings = {
        control-center-width = 400;
        notification-window-width = 360;
        timeout = 10;
        timeout-critical = 0;
        fit-to-screen = true;
        hide-on-clear = false;
        notification-icon-size = 48;
        text-empty = "No notifications";
      };
      # swaync loads its packaged stylesheet first and this as an override at the
      # same priority, so only the `:root` custom properties need restating —
      # everything downstream reads them through var().
      style = ''
        :root {
          --cc-bg: rgba(30, 30, 46, 0.96);
          --noti-bg: 30, 30, 46;
          --noti-bg-alpha: 0.96;
          --noti-bg-darker: rgb(24, 24, 37);
          --noti-bg-hover: rgb(49, 50, 68);
          --noti-bg-focus: rgba(69, 71, 90, 0.7);
          --noti-close-bg: rgb(69, 71, 90);
          --noti-close-bg-hover: rgb(88, 91, 112);
          --noti-border-color: rgba(137, 180, 250, 0.18);
          --text-color: rgb(205, 214, 244);
          --text-color-disabled: rgb(108, 112, 134);
          --bg-selected: rgb(137, 180, 250);
          --border-radius: 12px;
        }

        .notification-content .summary {
          color: var(--text-color);
          font-weight: 600;
        }

        .notification-content .body {
          color: rgb(166, 173, 200);
        }

        .control-center .widget-title > button.dnd,
        .control-center .widget-title > button.dnd:hover {
          color: rgb(243, 139, 168);
          border-color: rgb(243, 139, 168);
        }
      '';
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
