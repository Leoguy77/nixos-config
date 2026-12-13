#!/usr/bin/env python3
"""Scrolling now-playing label for waybar.

waybar's own `mpris` module truncates long titles -- it has no marquee -- so
this is a `custom` module instead: one process that prints a JSON line every
tick, sliding a window along "<title> - <artist>" and wrapping at the end.

Metadata comes from `playerctl --follow`, which blocks and emits a line on every
change instead of being polled. With no player running it simply never prints,
which leaves the label empty and `hide-empty-text` removes the module.

The ticks are the module's own loop, not waybar's `interval`: the config sets no
interval, so waybar reads our stdout continuously.
"""

import json
import subprocess
import sys
import threading
import time
from html import escape

PLAY = "\uf04b"
PAUSE = "\uf04c"
SEPARATOR = " - "

WIDTH = 26  # characters visible at once
STEP = 0.45  # seconds between scroll steps
HOLD = 8  # ticks to linger at the start before scrolling again
GAP = "   "  # blank space between the end and the wrapped start

# One line per metadata change; \x1f (unit separator) cannot appear in a title.
FORMAT = "{{status}}\x1f{{artist}}\x1f{{title}}"

lock = threading.Lock()
meta = {"label": "", "status": "Stopped", "changed": False, "tooltip": ""}


def follow():
    """Keep a `playerctl --follow` stream alive for the life of the process."""
    while True:
        try:
            proc = subprocess.Popen(
                ["playerctl", "--follow", "metadata", "--format", FORMAT],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
            )
        except OSError:
            time.sleep(2)
            continue

        for line in proc.stdout or ():
            parts = line.rstrip("\n").split("\x1f")
            if len(parts) != 3:
                continue
            status, artist, title = parts
            with lock:
                meta["label"] = SEPARATOR.join(p for p in (title, artist) if p)
                # The bar keeps one line, so the tooltip is where the full
                # credit goes. Markup, not plain text: waybar parses every
                # tooltip as markup (src/modules/custom.cpp:289-290). The parts
                # are escaped here because a title is arbitrary text -- an
                # unescaped `&` in "Simon & Garfunkel" would make the markup
                # unparseable and blank the module.
                meta["tooltip"] = "\n".join(
                    p
                    for p in (
                        f"<b>{escape(title)}</b>" if title else "",
                        f"<span color='#6c7086'>{escape(artist)}</span>" if artist else "",
                    )
                    if p
                )
                meta["status"] = status
                meta["changed"] = True

        # playerctl exited on its own (dbus restarted, or playerctld was
        # replaced). Retry rather than dying, or the bar would stay blank
        # until waybar itself restarted the module.
        time.sleep(1)


def emit(payload):
    print(json.dumps(payload), flush=True)


def main():
    threading.Thread(target=follow, daemon=True).start()

    step = 0
    while True:
        with lock:
            label, status = meta["label"], meta["status"]
            tooltip = meta["tooltip"]
            changed, meta["changed"] = meta["changed"], False

        if changed:
            step = 0

        if not label or status == "Stopped":
            emit({"text": ""})
        else:
            paused = status == "Paused"
            if paused:
                step = 0  # a paused track reads better from the top

            if len(label) <= WIDTH:
                shown = label
            else:
                pad = label + GAP
                # Holding at offset 0 is what makes the wrap readable: without
                # it the label would start sliding again the instant it lands.
                cycle = list(range(len(pad))) + [0] * HOLD
                pos = cycle[step % len(cycle)]
                shown = (pad + pad)[pos : pos + WIDTH]

            emit(
                {
                    # Escaped after windowing, never before: escaping first
                    # would let the window slice cut an entity in half
                    # ("&am" + "p;"), which is the same broken markup.
                    "text": f"{PAUSE if paused else PLAY}  {escape(shown)}",
                    "tooltip": tooltip,
                    "class": "paused" if paused else "playing",
                }
            )
            step += 1

        time.sleep(STEP)


if __name__ == "__main__":
    try:
        main()
    except (BrokenPipeError, KeyboardInterrupt):
        # waybar closed the pipe (module removed or bar restarting).
        sys.exit(0)
