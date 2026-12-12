#!/usr/bin/env python3
"""Read-only check that QNX SDP 8.0.6 is REALLY installed (not a phantom install).

Compares what is on disk and in the QNX Software Center profile registry with the exact package
versions pinned by the catalogue package com.qnx.qnx800.patchset806 (8.0.6.00398T202611040724L).
It never installs, removes or modifies anything, never contacts the network and never prints
licence keys, serials, cookies or account names.

Exit 0 = VERIFIED; 1 = NOT VERIFIED (phantom/empty/incomplete); 2 = INCONCLUSIVE (metadata unreadable).
This does NOT test qcc; run tools/environment_check.py afterwards. Host-side check only, no QNX execution.
"""
import glob
import gzip
import json
import os
import re
import sys

PATCHSET_ID = "com.qnx.qnx800.patchset806"
PATCHSET_VER = "8.0.6.00398T202611040724L"


def main(argv):
    home = os.path.expanduser("~")
    sdp = argv[1] if len(argv) > 1 else os.path.join(home, "qnx800")
    swu = os.path.join(home, ".qnx", "swupdate")
    problems, notes = [], []

    entries = os.listdir(sdp) if os.path.isdir(sdp) else None
    if entries is None:
        problems.append("%s does not exist" % sdp)
    elif not entries:
        problems.append("%s is empty (phantom or failed install)" % sdp)
    env = os.path.join(sdp, "qnxsdp-env.sh")
    if not os.path.isfile(env):
        problems.append("qnxsdp-env.sh missing")

    afd_path = os.path.join(swu, "cache", "metadata", ".packages", "metadata", PATCHSET_ID, PATCHSET_VER,
                            "ResourceDescriptor.afd")
    try:
        with open(afd_path, encoding="utf-8") as f:
            afd = json.load(f)
    except (OSError, ValueError) as exc:
        print("INCONCLUSIVE: cannot read cached %s descriptor (%s)" % (PATCHSET_ID, type(exc).__name__))
        return 2
    pins = {}
    for req in afd.get("requires", []):
        m = re.match(r"(?:root-package|package): (\S+) \(==([^)]+)\)(?: \[(.*)\])?", req)
        if m and "win32" not in (m.group(3) or ""):   # Linux host: ignore Windows-host-only packages
            pins[m.group(1)] = m.group(2)
    notes.append("patchset %s %s pins %d Linux-host/target packages" % (afd.get("id"), afd.get("version"), len(pins)))

    prof = sorted(glob.glob(os.path.join(swu, "swupdate_profiles", "org.eclipse.equinox.p2.engine",
                                         "profileRegistry", "com.qnx.qnx800*.profile", "*.profile.gz")))
    units = {}
    if prof:
        try:
            with gzip.open(prof[-1], "rt", encoding="utf-8") as f:
                text = f.read()
            for m in re.finditer(r"<unit id='([^']+)' version='([^']+)'", text):
                units[m.group(1)] = m.group(2)
            st = re.search(r"com\.qnx\.profile\.status' value='([^']*)'", text)
            notes.append("profile %s status=%s units=%d" % (os.path.basename(os.path.dirname(prof[-1])),
                                                          st.group(1) if st else "?", len(units)))
        except (OSError, ValueError) as exc:
            print("INCONCLUSIVE: cannot read profile (%s)" % type(exc).__name__)
            return 2
    else:
        problems.append("no qnx800 profile in the Software Center registry")

    if not units:
        problems.append("profile records 0 installed units")
    else:
        missing = [p for p in pins if p not in units]
        wrong = [(p, pins[p], units[p]) for p in pins if p in units and units[p] != pins[p]]
        if missing or wrong:
            if len(missing) == len(pins):
                print("INCONCLUSIVE: profile has %d units but none match the pinned package ids" % len(units))
                return 2
            problems.append("%d pinned packages missing, %d with a different version" % (len(missing), len(wrong)))
        else:
            notes.append("all %d pinned packages present at the exact pinned version" % len(pins))

    for n in notes:
        print("note:", n)
    if problems:
        for p in problems:
            print("FAIL:", p)
        print("RESULT: NOT VERIFIED (SDP 8.0.6 is not installed)")
        return 1
    print("RESULT: VERIFIED (files present, profile units equal the %s pins)" % PATCHSET_ID)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
