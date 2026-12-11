#!/usr/bin/env python3
"""Print this session's keybinds, grouped, from the compositor's live bind list.

The data comes from `hyprctl binds`, so this can never list a key that the
running config does not have: `binds.lua` is the only place a bind is defined,
and every one of them carries a "Category: what it does" description.

Run it in a terminal, or press Mod+G, which shows the same output in fuzzel.
"""

import json
import subprocess
import sys

# Hyprland's modifier bitmask (src/keybinds/*.cpp). Only the four a keyboard
# user can press are named; lock modifiers are deliberately skipped.
MODS = [(1, "Shift"), (4, "Ctrl"), (8, "Alt"), (64, "Super")]

# Keys whose Hyprland name is not what the keycap says. Everything not listed
# falls through to a simple title-case pass, which is right for letters,
# digits and F-keys.
PRETTY = {
    "Return": "Enter",
    "escape": "Esc",
    "left": "\u2190",
    "right": "\u2192",
    "up": "\u2191",
    "down": "\u2193",
    "XF86AudioRaiseVolume": "Volume Up",
    "XF86AudioLowerVolume": "Volume Down",
    "XF86AudioMute": "Mute",
    "XF86AudioMicMute": "Mic Mute",
    "XF86AudioPlay": "Play",
    "XF86AudioPause": "Pause",
    "XF86AudioNext": "Next Track",
    "XF86AudioPrev": "Previous Track",
    "XF86MonBrightnessUp": "Brightness Up",
    "XF86MonBrightnessDown": "Brightness Down",
}

# Mouse buttons arrive as "mouse:NNN"; the number is the Linux input code.
MOUSE = {"mouse:272": "Left-drag", "mouse:273": "Right-drag"}


def combo(bind):
    parts = [name for bit, name in MODS if bind["modmask"] & bit]
    key = bind["key"]
    if key in MOUSE:
        return "+".join(parts + [MOUSE[key]])
    if key in PRETTY:
        key = PRETTY[key]
    elif len(key) == 1:
        key = key.upper()
    elif not key.startswith("XF86"):
        key = key.capitalize()
    return "+".join(parts + [key]) if parts else key


def render(binds):
    """Format a list of `hyprctl binds -j` records into the printable list."""
    groups = {}
    for bind in binds:
        desc = bind.get("description") or ""
        # "Focus: left" -> group "Focus", text "left". A hand-added bind with no
        # description still shows up, under its own heading, rather than
        # disappearing from the list.
        if ": " in desc:
            category, text = desc.split(": ", 1)
        elif desc:
            category, text = desc, ""
        else:
            category, text = "(no description)", ""
        groups.setdefault(category, []).append((combo(bind), text, bind))

    if not groups:
        return ""

    width = max(len(c) for rows in groups.values() for c, _, _ in rows)

    # Categories in the order the sections appear in binds.lua, which is the
    # order a new user wants them: windows before workspaces, session last.
    order = [
        "Help", "Windows", "Focus", "Move", "Resize", "Workspaces",
        "Scratchpad", "Launchers", "Clipboard", "Screenshot",
        "Notifications", "Session", "Media",
    ]
    rank = {name: i for i, name in enumerate(order)}

    out = []
    for category in sorted(groups, key=lambda c: (rank.get(c, len(order)), c)):
        out.append("")
        out.append(category)
        for combo_text, text, bind in sorted(groups[category], key=lambda r: r[0]):
            note = text
            flags = []
            if bind.get("repeat"):
                flags.append("hold")
            if bind.get("locked"):
                flags.append("works when locked")
            if flags:
                note += f"  [{', '.join(flags)}]"
            out.append(f"  {combo_text.ljust(width)}  {note}".rstrip())

    return "\n".join(out[1:])


def self_check():
    """Asserts on the two things that can silently go wrong: the modmask decode
    and the description split. Run with --self-check."""
    base = {"modmask": 0, "key": "H", "mouse": False}
    assert combo({**base, "modmask": 64}) == "Super+H"
    assert combo({**base, "modmask": 65}) == "Shift+Super+H"
    assert combo({**base, "modmask": 64, "key": "left"}) == "Super+\u2190"
    assert combo({**base, "modmask": 64, "key": "Return"}) == "Super+Enter"
    assert combo({**base, "modmask": 64, "key": "XF86AudioPlay"}) == "Super+Play"
    assert combo({**base, "modmask": 64, "key": "mouse:272"}) == "Super+Left-drag"
    # No mods: the media keys must not render a leading "+".
    assert combo({**base, "key": "XF86AudioPlay"}) == "Play"

    text = render([
        {**base, "modmask": 64, "description": "Focus: left"},
        {**base, "modmask": 65, "description": "Resize: wider", "repeat": True},
        {**base, "modmask": 64, "key": "G", "description": ""},
    ])
    assert "Focus" in text and "left" in text
    assert "[hold]" in text, text
    assert "(no description)" in text, text
    # Categories must follow binds.lua order, not alphabetical.
    assert text.index("Focus") < text.index("Resize") < text.index("(no description)")
    return "self-check OK"


def main():
    if "--self-check" in sys.argv:
        return self_check()

    try:
        raw = subprocess.run(
            ["hyprctl", "binds", "-j"], capture_output=True, text=True, check=True
        ).stdout
    except (OSError, subprocess.CalledProcessError) as exc:
        sys.exit(f"hypr-keys: cannot read binds from Hyprland ({exc}). Is it running?")

    binds = json.loads(raw or "[]")
    if not binds:
        sys.exit("hypr-keys: Hyprland reports no binds at all.")
    return render(binds)


if __name__ == "__main__":
    print(main())
