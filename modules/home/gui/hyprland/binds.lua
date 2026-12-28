-- Keybinds. Loaded from config.lua via `require("binds")`.
--
-- The set is niri's, translated: Mod+T terminal, Mod+D launcher, Mod+L lock,
-- Mod+N notifications, Mod+X clipboard, Mod+Shift+S screenshot, Mod+Shift+E
-- power menu, the XF86 media keys through wayle's own audio commands, and the
-- focus/move/workspace keys on the right-hand cluster (H J K for
-- left/down/up, matching vim; L is the lock key, so right is Mod+Right).
--
-- Direction names: Hyprland takes "l"/"d"/"u"/"r" — the hyprlang names — and
-- also accepts the spelled-out "left"/"down"/"up"/"right" (both verified with
-- --verify-config). Spelled out here because "l" reading as both "left" and
-- "ell" is the kind of thing that gets copied wrong later.
--
-- `SUPER` is Hyprland's name for the Windows key (Mod4). Hyprland ships NO
-- default binds at all, so unlike niri's config.kdl there is nothing to
-- override — every bind below is new.

local M = "SUPER"

-- Every bind below carries a `description` of the form "Category: what it does".
-- That is load-bearing, not decoration: `hypr-keys` (Mod+G) reads
-- `hyprctl binds` and prints them grouped by that category, so a keybind is
-- defined here and NOWHERE else -- there is no second table to drift out of
-- date. A bind with no description appears in the list as "(no description)"
-- rather than vanishing, so a forgotten one is visible instead of silent.

-- Shared option sets. Volume and brightness must keep working on the lock
-- screen and must ramp while held, which is the `locked`/`repeating` pair
-- below; media transport is `locked` only (holding skip should not skip five
-- tracks).
local function ramp(description)
  return { locked = true, repeating = true, description = description }
end
local function transport(description)
  return { locked = true, description = description }
end

-- ── Windows ─────────────────────────────────────────────────────────────────
hl.bind(M .. " + Q", hl.dsp.window.close(), { description = "Windows: close" })
hl.bind(M .. " + F", hl.dsp.window.fullscreen({ action = "toggle" }), { description = "Windows: fullscreen" })
hl.bind(M .. " + V", hl.dsp.window.float({ action = "toggle" }), { description = "Windows: float / unfloat" })
hl.bind(M .. " + P", hl.dsp.window.pseudo(), { description = "Windows: pseudo-tile" })

-- Both only act on a FLOATING window; on a tiled one they are silent no-ops
-- (pin answers "Window does not qualify to be pinned"). Stated in the
-- description so the key list does not look broken.
hl.bind(M .. " + O", hl.dsp.window.pin(), { description = "Windows: pin (floating only)" })
hl.bind(M .. " + C", hl.dsp.window.center(), { description = "Windows: center (floating only)" })

-- Resize by dragging the border with the mouse, and move by dragging anywhere
-- with the mod key held. Both are mouse-mode binds, which is why they take a
-- `{ mouse = true }` options table rather than a key name that looks like
-- "mouse:272".
hl.bind(M .. " + mouse:272", hl.dsp.window.drag(), { mouse = true, description = "Windows: move by dragging" })
hl.bind(M .. " + mouse:273", hl.dsp.window.resize(), { mouse = true, description = "Windows: resize by dragging" })

-- ── Focus / move / swap ─────────────────────────────────────────────────────
-- HJKL mirrors vim, and is what the hand already does on this desktop —
-- except Mod+L, which is the lock key here exactly as it is in niri's
-- config.kdl. niri takes the same trade and leans on Mod+Right for
-- focus-column-right (default-config.kdl:410), so the arrows finish the set.
-- All four arrows are bound, not only Mod+Right: H/J/K already cover
-- left/down/up, so "the arrows finish the set" means the arrows too, and a
-- user pressing Mod+Left on a desktop whose H works gets a silent dead key.
hl.bind(M .. " + H", hl.dsp.focus({ direction = "left" }), { description = "Focus: left" })
hl.bind(M .. " + J", hl.dsp.focus({ direction = "down" }), { description = "Focus: down" })
hl.bind(M .. " + K", hl.dsp.focus({ direction = "up" }), { description = "Focus: up" })
hl.bind(M .. " + left", hl.dsp.focus({ direction = "left" }), { description = "Focus: left" })
hl.bind(M .. " + down", hl.dsp.focus({ direction = "down" }), { description = "Focus: down" })
hl.bind(M .. " + up", hl.dsp.focus({ direction = "up" }), { description = "Focus: up" })
hl.bind(M .. " + right", hl.dsp.focus({ direction = "right" }), { description = "Focus: right" })

hl.bind(M .. " + SHIFT + H", hl.dsp.window.swap({ direction = "left" }), { description = "Move: swap with window left" })
hl.bind(M .. " + SHIFT + J", hl.dsp.window.swap({ direction = "down" }), { description = "Move: swap with window down" })
hl.bind(M .. " + SHIFT + K", hl.dsp.window.swap({ direction = "up" }), { description = "Move: swap with window up" })
hl.bind(M .. " + SHIFT + L", hl.dsp.window.swap({ direction = "right" }), { description = "Move: swap with window right" })

-- Arrow keys repeat: `repeating` keeps the dispatcher firing while held, which
-- is the difference between nudging a window 10px and holding to resize it.
-- Tiled windows do not resize -- these need Mod+V first, same as pin/center.
hl.bind(M .. " + SHIFT + left", hl.dsp.window.resize({ x = -10, y = 0 }), { repeating = true, description = "Resize: narrower" })
hl.bind(M .. " + SHIFT + right", hl.dsp.window.resize({ x = 10, y = 0 }), { repeating = true, description = "Resize: wider" })
hl.bind(M .. " + SHIFT + up", hl.dsp.window.resize({ x = 0, y = -10 }), { repeating = true, description = "Resize: shorter" })
hl.bind(M .. " + SHIFT + down", hl.dsp.window.resize({ x = 0, y = 10 }), { repeating = true, description = "Resize: taller" })

-- ── Workspaces ──────────────────────────────────────────────────────────────
-- Nine numbered workspaces on the top row, with Mod+SHIFT sending a window to
-- one. `follow = false` because niri's move-window-to-workspace leaves you
-- where you are; without it Hyprland drags the view along and you lose the
-- window you were working in.
for i = 1, 9 do
  hl.bind(M .. " + " .. i, hl.dsp.focus({ workspace = i }), {
    description = "Workspaces: go to " .. i,
  })
  hl.bind(M .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i, follow = false }), {
    description = "Workspaces: send window to " .. i,
  })
end

-- Mod+D is the launcher, as it is in niri, so the previous/next pair sits on
-- U/I — the same two keys niri puts focus-workspace-up/down on
-- (default-config.kdl:461-462), in the same directions: U is down/next.
--
-- `+1`/`-1`, NOT `e+1`/`e-1`. Both selectors exist and both look right, but
-- `e+1` is "next EXISTING workspace" and Hyprland destroys a workspace when
-- its last window leaves. On a fresh session 1 is the only workspace, so `e+1`
-- matches nothing and the key is a permanent no-op that still answers `ok` —
-- verified: five dispatches, the active workspace never moved. `+1` creates the
-- next workspace and moves to it, which is what niri's focus-workspace-down
-- does.
hl.bind(M .. " + U", hl.dsp.focus({ workspace = "+1" }), { description = "Workspaces: next" })
hl.bind(M .. " + I", hl.dsp.focus({ workspace = "-1" }), { description = "Workspaces: previous" })
hl.bind(M .. " + SHIFT + U", hl.dsp.window.move({ workspace = "+1", follow = false }), { description = "Workspaces: send window to next" })
hl.bind(M .. " + SHIFT + I", hl.dsp.window.move({ workspace = "-1", follow = false }), { description = "Workspaces: send window to previous" })

-- Scratchpad. Mod+W toggles it into view; the workspace is declared as
-- special:magic in config.lua so it has its own gaps rather than inheriting the
-- tiled ones.
hl.bind(M .. " + W", hl.dsp.workspace.toggle_special("magic"), { description = "Scratchpad: show / hide" })
hl.bind(M .. " + SHIFT + W", hl.dsp.window.move({ workspace = "special:magic", follow = false }), { description = "Scratchpad: send window to it" })

-- ── Session ─────────────────────────────────────────────────────────────────
-- Mod+M rather than Mod+Shift+Q: the letter is what wlogout's "logout" button
-- is, and it is one key away from the lock. Both go through wlogout in the
-- power menu case, so an accidental exit is not one keypress away.
hl.bind(M .. " + M", hl.dsp.exit(), { description = "Session: log out" })
hl.bind(M .. " + L", hl.dsp.exec_cmd("hyprlock"), { description = "Session: lock screen" })
hl.bind(M .. " + SHIFT + E", hl.dsp.exec_cmd("wlogout -b 6"), { description = "Session: power menu" })

-- ── Launchers ───────────────────────────────────────────────────────────────
hl.bind(M .. " + T", hl.dsp.exec_cmd("kitty"), { description = "Launchers: terminal" })
hl.bind(M .. " + Return", hl.dsp.exec_cmd("kitty"), { description = "Launchers: terminal" })
hl.bind(M .. " + D", hl.dsp.exec_cmd("fuzzel"), { description = "Launchers: app launcher" })
-- Do-not-disturb and clear-all stay on keys; the notification LIST moved to the
-- bar's bell module, because wayle exposes no CLI or D-Bus method to open a
-- dropdown -- clicking the module is the only door to it. Mod+N was that list,
-- so it now toggles DND and Shift+Mod+N clears, which keeps both reachable.
hl.bind(M .. " + N", hl.dsp.exec_cmd("wayle notify dnd"), { description = "Notifications: do not disturb" })
hl.bind(M .. " + SHIFT + N", hl.dsp.exec_cmd("wayle notify dismiss-all"), { description = "Notifications: clear all" })

-- Clipboard history. The picker is fuzzel in dmenu mode reading `cliphist
-- list`, and the chosen line goes back through `cliphist decode` into wl-copy.
-- The line's leading ID is why decode takes the whole line rather than the
-- text. `hl.exec_cmd` runs under /bin/sh -c
-- (src/config/supplementary/executor/Executor.cpp:207), so the pipeline works
-- as written.
hl.bind(
  M .. " + X",
  hl.dsp.exec_cmd(
    "cliphist list | fuzzel --dmenu --prompt='Clipboard: ' --width=60 | cliphist decode | wl-copy"
  ),
  { description = "Clipboard: history picker" }
)

-- Region screenshot you can mark up before sending. slurp picks the region,
-- grim captures it, satty annotates; `--copy-command wl-copy` is load-bearing
-- because satty's default copy tool is xclip, which does not exist here.
hl.bind(
  M .. " + SHIFT + S",
  hl.dsp.exec_cmd(
    "grim -g \"$(slurp)\" - | satty --filename - --copy-command wl-copy --actions-on-enter save-to-clipboard,exit"
  ),
  { description = "Screenshot: region, then annotate" }
)

-- ── Media / brightness ──────────────────────────────────────────────────────
-- Through wayle and brightnessctl directly. swayosd-client is gone with
-- swayosd: wayle watches PipeWire and the backlight itself and draws its own
-- OSD for any change, whoever made it (verified -- `wpctl set-volume` and
-- `brightnessctl set` both pop it), so calling a dedicated OSD client would
-- move the value twice or draw a second, competing bar.
--
-- The `ramp`/`transport` helpers at the top of this file carry
-- `locked`/`repeating`; only the description differs per key.
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wayle audio output-volume +5"), ramp("Media"))
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wayle audio output-volume -5"), ramp("Media"))
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wayle audio output-mute"), ramp("Media"))
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("wayle audio input-mute"), ramp("Media"))
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("brightnessctl -q set 2%+"), ramp("Media"))
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl -q set 2%-"), ramp("Media"))

-- Media transport goes straight to playerctl: it has no OSD.
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), transport("Media"))
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), transport("Media"))
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), transport("Media"))
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), transport("Media"))

-- ── Help ────────────────────────────────────────────────────────────────────
-- Generated from this file through `hyprctl binds`, so it cannot list a key
-- that no longer exists. It opens fuzzel twice rather than once: 94 binds do
-- not fit on screen (about 36 rows), and fuzzel does not scroll -- the flat
-- list hid everything below Launchers, which read as "Mod+D is missing". Two
-- levels do fit: 13 categories, then at most 22 binds in one.
hl.bind(M .. " + G", hl.dsp.exec_cmd("hypr-keys --menu"),
  { description = "Help: show this key list" })
