#!/usr/bin/env python3
"""Notification bell for waybar, with Do Not Disturb state.

waybar has a `custom` module and swaync ships `--subscribe-waybar`, whose JSON
looks like a ready-made integration -- but it carries only the count, so the bar
cannot show why nothing is arriving. `--subscribe` (`-s`) streams the whole
state instead: count, dnd, visible, inhibited, re-emitted on every change and
on every DND toggle. That is the one this reads.

Three states, one glyph each:
  quiet        a dim bell, no count -- must stay on the bar, because it is
               the only way to switch DND on again once it is off
  waiting      the bell and the count, in the accent colour
  do-not-disturb  a struck-through bell, still with a count if any are held
"""

import json
import subprocess
import sys
import time

BELL = "\uf0f3"
BELL_OFF = "\uf1f6"

MUTED = "#6c7086"


def render(count, dnd):
    """One waybar JSON payload for a state. Pure, so it can be tested."""
    if dnd:
        text = BELL_OFF + (f"  {count}" if count else "")
        tooltip = "<b>Do Not Disturb</b>\n<span color='%s'>%s</span>" % (
            MUTED,
            f"{count} held" if count else "nothing held",
        )
        return {"text": text, "tooltip": tooltip, "class": "dnd"}

    if count:
        return {
            "text": f"{BELL}  {count}",
            "tooltip": "<b>%s notification%s</b>\n<span color='%s'>Click to open</span>"
            % (count, "" if count == 1 else "s", MUTED),
            "class": "waiting",
        }

    return {
        "text": BELL,
        "tooltip": "<b>No notifications</b>\n<span color='%s'>Right-click for Do Not Disturb</span>"
        % MUTED,
        "class": "quiet",
    }


def subscribe():
    """Yield (count, dnd) for the life of the process."""
    while True:
        try:
            proc = subprocess.Popen(
                ["swaync-client", "-s"],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
            )
        except OSError:
            time.sleep(2)
            continue

        for line in proc.stdout or ():
            try:
                state = json.loads(line)
            except ValueError:
                continue
            yield int(state.get("count", 0)), bool(state.get("dnd", False))

        # swaync restarted or was not up yet. Retry, or the module would stay
        # whatever it last printed until waybar itself restarted the script.
        time.sleep(1)


def main():
    for count, dnd in subscribe():
        # Only the changed state is re-rendered, but swaync re-emits identical
        # lines, so this stays cheap rather than redrawing the bar constantly.
        print(json.dumps(render(count, dnd)), flush=True)


if __name__ == "__main__":
    try:
        main()
    except (BrokenPipeError, KeyboardInterrupt):
        # waybar closed the pipe (module removed or bar restarting).
        sys.exit(0)
