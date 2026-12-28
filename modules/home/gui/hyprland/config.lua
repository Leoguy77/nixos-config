-- Hyprland compositor config — edit this file directly, then `hyprctl reload`.
--
-- Home Manager symlinks it out of the store (mkOutOfStoreSymlink in
-- hyprland.nix), so an edit goes live without a rebuild. The mechanism is two
-- properties of the Lua config manager, both read out of the 0.57 source:
--
--   * it PREPENDS `<dir of hyprland.lua>/?.lua` to package.path
--     (src/config/lua/ConfigManager.cpp:517-528), so `require("config")` in the
--     generated hyprland.lua resolves to this file next to it;
--   * `reload()` clears package.loaded for every non-stdlib module before
--     re-running the config (ConfigManager.cpp:620, "so require() re-executes
--     them"), so a reload really does re-read this file instead of serving a
--     cached one.
--
-- hyprlang is gone in 0.57: a `general { gaps_in = 3 }` conf fails with
-- "attempt to call a nil value (global 'general')" and Lua is the only provider,
-- which is why hyprland.nix pins `configType = "lua"` (Home Manager's default
-- still resolves to hyprlang for stateVersion 24.11).
--
-- Validate any edit WITHOUT touching the running session:
--   Hyprland --verify-config -c modules/home/gui/hyprland/config.lua
-- That catches a misspelled hl.config key (exit 1) but NOT a misspelled
-- dispatcher field — an unknown key inside hl.dsp.window.resize() verifies
-- clean and silently does nothing.

-- ── Environment ─────────────────────────────────────────────────────────────
-- XCURSOR_SIZE matches home.pointerCursor.size in hyprland.nix. Hyprland does
-- not read it from anywhere else, and a mismatch draws the cursor at the wrong
-- size in some clients but not others.
hl.env("XCURSOR_SIZE", "24")
hl.env("XCURSOR_THEME", "Adwaita")

-- ── Look ────────────────────────────────────────────────────────────────────
-- Catppuccin Mocha, the same palette as fuzzel/wayle/wlogout/hyprlock in
-- hyprland.nix: base #1e1e2e, surface0 #313244, surface1 #45475a, overlay0
-- #6c7086, text #cdd6f4, blue #89b4fa.
--
-- No blur on windows. Hyprland's blur is a per-frame GPU pass over every
-- blurred surface, and on this box (Intel UHD 620, no dGPU) the cost shows up
-- as input latency in the compositor, not as low game framerates somewhere
-- else. The Hyprland look that survives without it is the border, the gaps and
-- the rounding.
hl.config({
  general = {
    border_size = 2,
    gaps_in = 4,
    -- 0, not 8: no margin between a window and the screen edge. `gaps_in`
    -- above stays, so neighbouring windows are still separated -- only the
    -- outer inset is gone. The 2px border is what remains at the edge.
    gaps_out = 0,
    layout = "dwindle",

    -- Solid, not a gradient: `col.active_border` takes one colour, and the
    -- two-colour angle form is a different type that hl.config will reject.
    -- Colours are 8-digit hex inside rgba(). The form the hyprlang docs show,
    -- rgba(69,71,90,0.66), also parses, but the comma-separated R,G,B with a
    -- hex alpha on the end -- rgba(69,71,5aaa) -- is rejected outright
    -- (verified with --verify-config), so alpha goes on the hex string.
    col = {
      active_border = "rgba(89b4faee)",
      inactive_border = "rgba(45475aaa)",
    },
  },

  decoration = {
    -- 6, not 0: this is what makes the inactive window read as a separate
    -- surface rather than a cut-out in the wallpaper. Small enough that it does
    -- not eat titlebar space.
    rounding = 6,

    active_opacity = 1.0,
    inactive_opacity = 1.0,

    shadow = {
      enabled = true,
      range = 8,
      render_power = 3,
      color = "rgba(11111baa)",
      color_inactive = "rgba(11111b66)",
    },

    blur = {
      enabled = false,
      size = 4,
      passes = 2,
      -- Load-bearing even with blur off: without it a translucent window
      -- (kitty's opacity, hyprlock's background) shows the raw composited
      -- content through, which is not what the theme was tuned against.
      new_optimizations = true,
      ignore_opacity = true,
    },
  },

  -- Animations off. Not a taste call: this config is the one being evaluated
  -- for daily use on a 15W Comet Lake laptop, and a workspace slide is the
  -- single cheapest thing to drop. Turn `enabled` on to try them.
  animations = {
    enabled = false,
  },

  dwindle = {
    -- Keeps the split direction you chose instead of re-deriving it from the
    -- window's size on every open, so a window opened while tile A is focused
    -- does not silently land on the other side.
    preserve_split = true,
  },

  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    -- Catppuccin base, so the strip revealed during a workspace switch is not
    -- the default teal.
    background_color = "rgb(1e1e2e)",
    middle_click_paste = true,
    -- Hyprland's "application not responding" dialog. Without it a hung
    -- client freezes the workspace with no way to close just that window.
    enable_anr_dialog = true,
    -- LOAD-BEARING, and the opposite of the default (false —
    -- src/config/values/ConfigValues.cpp:586). hypridle blanks the panel with
    -- `dpms off` after 10 minutes; with this false a keypress does NOT bring it
    -- back, so the lock screen would be painted onto a dark panel with no way
    -- to wake it short of a VT switch. hypridle's on-resume is the proper wake
    -- path; this is the belt to that pair of braces.
    key_press_enables_dpms = true,
  },

  -- Hyprland does NOT read the keyboard layout from
  -- org.freedesktop.locale1 the way niri does — there is no locale1 reference
  -- in the source at all. So `de` is stated here even though
  -- services.xserver.xkb.layout is already `de`; leaving it out silently gives
  -- a US layout that nothing else corrects.
  input = {
    kb_layout = "de",
    numlock_by_default = true,
    sensitivity = 0,
    accel_profile = "flat",
    -- Close, then focus what was last active, rather than the next tile in
    -- layout order. Same behaviour as niri. This lives under `input`, not
    -- `misc` (misc.focus_on_close is an unknown key -- verified).
    focus_on_close = 2,

    touchpad = {
      tap_to_click = true,
      natural_scroll = true,
      disable_while_typing = true,
    },
  },

  cursor = {
    -- A warp moves the pointer to the middle of a newly focused window. That is
    -- the one input behaviour this desktop has never had on.
    no_warps = true,
  },

  xwayland = {
    -- Without this an X11 client on the 1.25-scaled output renders at 1x and
    -- draws a postage stamp.
    force_zero_scaling = true,
  },

  ecosystem = {
    no_update_news = true,
    no_donation_nag = true,
  },
})

-- The one output. `output = ""` means "every output", which on a laptop is the
-- internal panel; `mode = "preferred"` takes its EDID mode (1920x1080@60 here)
-- and `position = "auto"` lays outputs left to right if a second one appears.
-- 1.25 matches the scale niri runs on this panel, so the session looks the same
-- size whichever compositor is chosen.
hl.monitor({
  output = "",
  mode = "preferred",
  position = "auto",
  scale = 1.25,
})

-- ── Rules ───────────────────────────────────────────────────────────────────
-- Only the rules this desktop actually needs; Hyprland ships none.

-- Picture-in-Picture floats in the corner at a fixed size instead of being
-- tiled into a half-empty tile. `size` is in layout pixels, so it is written at
-- the 1.25 scale the panel runs at (854x480 logical).
hl.window_rule({
  name = "pip-float",
  match = { title = "Picture-in-Picture" },
  float = true,
  size = { 854, 480 },
})

-- The audio mixer is a dialog, not a document.
hl.window_rule({
  name = "pavucontrol-float",
  match = { class = "org.pulseaudio.pavucontrol" },
  float = true,
})

-- The keybind list used to open in a kitty pager; it now uses two fuzzel
-- screens, so this rule only catches a leftover pager window. Kept because
-- `hypr-keys` without --menu still prints the full list for a terminal.
hl.window_rule({
  name = "keybind-list-float",
  match = { class = "keybind-list" },
  float = true,
})

-- The scratchpad keeps an inset of its own: with `gaps_out = 0` a single
-- floating window would otherwise sit flush against the screen edge, which
-- reads as a tiling artefact rather than a summoned scratchpad.
hl.workspace_rule({ workspace = "special:magic", gaps_out = 16 })

-- The bar and the OSD are layer surfaces; animating them slides the whole top
-- edge in on every reload for no benefit. `namespace` matches the layer-shell
-- namespace, which wayle builds per output and per surface: `wayle-bar-eDP-1`
-- for the bar (verified with `hyprctl layers`). The OSD is `wayle-osd`, and the
-- notification popups are `wayle-notification-*` on the overlay layer.
hl.layer_rule({ match = { namespace = "^(wayle-bar|wayle-osd|wayle-notification)" }, no_anim = true })

-- ── Startup ────────────────────────────────────────────────────────────────
-- `hl.on("hyprland.start")`, NOT a top-level `hl.exec_cmd`. A bare hl.exec_cmd
-- runs on every config reload (ConfigManager.cpp:620 re-executes the whole
-- file), so a top-level swaybg would stack a second wallpaper on each edit. A
-- start hook fires once.
--
-- Home Manager registers its own start hook for the systemd environment, and
-- two registrations coexist (verified with --verify-config), so this is an
-- addition, not a replacement.
--
-- Idle handling is deliberately NOT here: hypridle runs as a systemd service
-- (services.hypridle in hyprland.nix) that binds to hyprland-session.target.
hl.on("hyprland.start", function()
  -- Wallpaper. Hyprland draws no background of its own.
  hl.exec_cmd("swaybg -i " .. os.getenv("HOME") .. "/.config/hypr/wallpaper.png -m fill")

  -- The shell is NOT started here: it runs as a systemd user service
  -- (systemd.user.services.wayle in hyprland.nix) bound to
  -- hyprland-session.target. Starting it from this hook as well would race the
  -- service for the same layer surfaces.
end)

-- Keybinds live in their own file so a key change does not re-read the whole
-- config. Loaded last, so the functions it references are already defined.
require("binds")
