-- Keybinds. Loaded from config.lua via `require("binds")`.
--
-- The set is niri's, translated: Mod+T terminal, Mod+D launcher, Mod+L lock,
-- Mod+N notifications, Mod+X clipboard, Mod+Shift+S screenshot, Mod+Shift+E
-- power menu, the XF86 media keys through swayosd-client, and the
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

-- ── Windows ─────────────────────────────────────────────────────────────────
hl.bind(M .. " + Q", hl.dsp.window.close())
hl.bind(M .. " + F", hl.dsp.window.fullscreen({ action = "toggle" }))
hl.bind(M .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(M .. " + P", hl.dsp.window.pseudo())
hl.bind(M .. " + O", hl.dsp.window.pin())
hl.bind(M .. " + C", hl.dsp.window.center())

-- Resize by dragging the border with the mouse, and move by dragging anywhere
-- with the mod key held. Both are mouse-mode binds, which is why they take a
-- `{ mouse = true }` options table rather than a key name that looks like
-- "mouse:272".
hl.bind(M .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(M .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- ── Focus / move / swap ─────────────────────────────────────────────────────
-- HJKL mirrors vim, and is what the hand already does on this desktop —
-- except Mod+L, which is the lock key here exactly as it is in niri's
-- config.kdl. niri takes the same trade and leans on Mod+Right for
-- focus-column-right (default-config.kdl:410), so the arrows finish the set.
-- All four arrows are bound, not only Mod+Right: H/J/K already cover
-- left/down/up, so "the arrows finish the set" means the arrows too, and a
-- user pressing Mod+Left on a desktop whose H works gets a silent dead key.
hl.bind(M .. " + H", hl.dsp.focus({ direction = "left" }))
hl.bind(M .. " + J", hl.dsp.focus({ direction = "down" }))
hl.bind(M .. " + K", hl.dsp.focus({ direction = "up" }))
hl.bind(M .. " + left", hl.dsp.focus({ direction = "left" }))
hl.bind(M .. " + down", hl.dsp.focus({ direction = "down" }))
hl.bind(M .. " + up", hl.dsp.focus({ direction = "up" }))
hl.bind(M .. " + right", hl.dsp.focus({ direction = "right" }))

hl.bind(M .. " + SHIFT + H", hl.dsp.window.swap({ direction = "left" }))
hl.bind(M .. " + SHIFT + J", hl.dsp.window.swap({ direction = "down" }))
hl.bind(M .. " + SHIFT + K", hl.dsp.window.swap({ direction = "up" }))
hl.bind(M .. " + SHIFT + L", hl.dsp.window.swap({ direction = "right" }))

-- Arrow keys repeat: `repeating` keeps the dispatcher firing while held, which
-- is the difference between nudging a window 10px and holding to resize it.
hl.bind(M .. " + SHIFT + left", hl.dsp.window.resize({ x = -10, y = 0 }), { repeating = true })
hl.bind(M .. " + SHIFT + right", hl.dsp.window.resize({ x = 10, y = 0 }), { repeating = true })
hl.bind(M .. " + SHIFT + up", hl.dsp.window.resize({ x = 0, y = -10 }), { repeating = true })
hl.bind(M .. " + SHIFT + down", hl.dsp.window.resize({ x = 0, y = 10 }), { repeating = true })

-- ── Workspaces ──────────────────────────────────────────────────────────────
-- Nine numbered workspaces on the top row, with Mod+SHIFT sending a window to
-- one. `follow = false` because niri's move-window-to-workspace leaves you
-- where you are; without it Hyprland drags the view along and you lose the
-- window you were working in.
for i = 1, 9 do
  hl.bind(M .. " + " .. i, hl.dsp.focus({ workspace = i }))
  hl.bind(M .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i, follow = false }))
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
hl.bind(M .. " + U", hl.dsp.focus({ workspace = "+1" }))
hl.bind(M .. " + I", hl.dsp.focus({ workspace = "-1" }))
hl.bind(M .. " + SHIFT + U", hl.dsp.window.move({ workspace = "+1", follow = false }))
hl.bind(M .. " + SHIFT + I", hl.dsp.window.move({ workspace = "-1", follow = false }))

-- Scratchpad. Mod+W toggles it into view; the workspace is declared as
-- special:magic in config.lua so it has its own gaps rather than inheriting the
-- tiled ones.
hl.bind(M .. " + W", hl.dsp.workspace.toggle_special("magic"))
hl.bind(M .. " + SHIFT + W", hl.dsp.window.move({ workspace = "special:magic", follow = false }))

-- ── Session ─────────────────────────────────────────────────────────────────
-- Mod+M rather than Mod+Shift+Q: the letter is what wlogout's "logout" button
-- is, and it is one key away from the lock. Both go through wlogout in the
-- power menu case, so an accidental exit is not one keypress away.
hl.bind(M .. " + M", hl.dsp.exit())
hl.bind(M .. " + L", hl.dsp.exec_cmd("hyprlock"))
hl.bind(M .. " + SHIFT + E", hl.dsp.exec_cmd("wlogout -b 6"))

-- ── Launchers ───────────────────────────────────────────────────────────────
hl.bind(M .. " + T", hl.dsp.exec_cmd("kitty"))
hl.bind(M .. " + Return", hl.dsp.exec_cmd("kitty"))
hl.bind(M .. " + D", hl.dsp.exec_cmd("fuzzel"))
-- `-t` opens the control centre; `-d` toggles do-not-disturb; `-C` clears.
hl.bind(M .. " + N", hl.dsp.exec_cmd("swaync-client -t"))
hl.bind(M .. " + SHIFT + N", hl.dsp.exec_cmd("swaync-client -d"))
hl.bind(M .. " + SHIFT + C", hl.dsp.exec_cmd("swaync-client -C"))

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
  )
)

-- Region screenshot you can mark up before sending. slurp picks the region,
-- grim captures it, satty annotates; `--copy-command wl-copy` is load-bearing
-- because satty's default copy tool is xclip, which does not exist here.
hl.bind(
  M .. " + SHIFT + S",
  hl.dsp.exec_cmd(
    "grim -g \"$(slurp)\" - | satty --filename - --copy-command wl-copy --actions-on-enter save-to-clipboard,exit"
  )
)

-- ── Media / brightness ──────────────────────────────────────────────────────
-- Through swayosd-client, which performs the action AND draws the bar. It is a
-- full replacement for wpctl/brightnessctl, not an add-on: pairing it with them
-- would move the volume twice per press.
--
-- `locked = true` because volume and brightness should still work on a locked
-- screen; `repeating = true` so holding the key ramps instead of stepping once.
local volume = { locked = true, repeating = true }
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("swayosd-client --output-volume raise"), volume)
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("swayosd-client --output-volume lower"), volume)
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("swayosd-client --output-volume mute-toggle"), volume)
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("swayosd-client --input-volume mute-toggle"), volume)
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("swayosd-client --brightness raise"), volume)
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("swayosd-client --brightness lower"), volume)

-- Media transport goes straight to playerctl: it has no OSD, and swayosd's
-- player bar needs `--player all|auto`, which is a behaviour change nobody
-- asked for. Locked so a track can be skipped without unlocking.
local media = { locked = true }
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), media)
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), media)
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), media)
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), media)
