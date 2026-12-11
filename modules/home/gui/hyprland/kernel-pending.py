#!/usr/bin/env python3
"""Report whether the booted system is the one the profile will boot.

Why this exists: this host boots the newest generation (systemd-boot picks it),
and a hibernation image can only be restored by the kernel that wrote it
(RESTORE_MAGIC is build-time, so a different kernel aborts with "Unrecognized
hibernate image header format!"). A generation switched while the laptop is
hibernating turns the next resume into a cold boot with the session lost.

The test is the same one `nixos-rebuild`'s auto-upgrade uses to decide whether
a reboot is due: compare the three files that make a NixOS boot (kernel, initrd,
modules) between what is running and what the profile points at. Both are
world-readable, so no root helper is needed.

Prints waybar `return-type: json` on stdout. Empty text means no reboot is
pending, and `hide-empty-text` in the module config removes the module then.

Ported from modules/home/gui/niri/plugins/kernel-pending/widget.luau, which
does the same test on the niri session's bar.
"""

import json
import os
import re
import sys

BOOT = "/run/booted-system/"
NEXT = "/nix/var/nix/profiles/system/"
FILES = ("kernel", "initrd", "kernel-modules")

# Store paths are <hash>-linux-7.3.5, so the prefix is the hash, not "linux".
# Search, do not match at the start -- the niri plugin this ports from used
# `part:match("linux%-(%d[%w%.%-]*)$")`, which is this same search anchored at
# the end of the component.
VERSION = re.compile(r"linux-(\d[\w.\-]*)$")


def version(path):
    """Store hash to human version, e.g. '...-linux-7.3.5' -> '7.3.5'."""
    for part in path.split("/"):
        found = VERSION.search(part)
        if found:
            # `kernel-modules` ends in `-modules`; the version is the part
            # before it. Only the kernel path is ever used for the version, but
            # the helper should not lie if it ever gets the modules path.
            return found.group(1).removesuffix("-modules")
    return "?"


def read(path):
    try:
        return os.path.realpath(path)
    except OSError:
        return ""


def main():
    booted = [read(BOOT + f) for f in FILES]
    next_boot = [read(NEXT + f) for f in FILES]

    # A missing link on either side means we cannot tell, and claiming a reboot
    # is pending would put a permanent warning in the bar. Stay silent instead.
    if not all(booted) or not all(next_boot):
        print(json.dumps({"text": ""}))
        return

    if booted == next_boot:
        print(json.dumps({"text": ""}))
        return

    running = version(booted[0])
    installed = version(next_boot[0])

    print(json.dumps({
        "text": installed,
        "alt": "pending",
        # A real CR, not the two characters `\r`: json.dumps turns a CR into the
        # `\r` escape, which is the form waybar's man page asks for as a
        # tooltip line break (waybar-custom.5, RETURN-TYPE). A literal
        # backslash-r survives the JSON parse and prints as "\r" in the
        # tooltip -- only when a reboot is pending, i.e. the one time it is read.
        "tooltip": f"Reboot to apply {installed}\rRunning {running}",
        "class": "pending",
    }))


if __name__ == "__main__":
    sys.exit(main())
