#!/usr/bin/env python3
"""TimeFence environment probe (read-only).

Reports what is actually present on the build host: OS, compilers, QNX SDP,
QEMU/KVM. It never installs anything and never infers success: a check is
PASS only if the file/command was found and (where applicable) executed.

Usage:  python3 tools/environment_check.py [--image PATH]
Exit:   0 = a trivial QNX program compiled and linked with qcc, 2 = host-only (no usable qcc),
        1 = probe error.
Exit 0 proves only that qcc can build a program. It does not prove that a QNX target exists,
boots or runs anything.
"""
import argparse
import os
import platform
import shutil
import subprocess
import sys
import tempfile

QNX_HEADERS = ("usr/include/sys/neutrino.h", "usr/include/sys/procmgr.h",
               "usr/include/sys/procfs.h", "usr/include/sys/debug.h")
HOST_TOOLS = ("gcc", "make", "cmake", "python3", "git", "ssh", "scp",
              "qemu-system-x86_64", "qemu-img")


def run(cmd, timeout=20):
    """Run cmd, return (rc, first non-empty output line or '')."""
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return -1, str(exc)
    out = (p.stdout or "") + (p.stderr or "")
    first = next((ln.strip() for ln in out.splitlines() if ln.strip()), "")
    return p.returncode, first


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", help="path to a QNX QEMU disk/IFS image to check")
    args = ap.parse_args()
    rows = []  # (area, check, status, detail)

    def add(area, check, status, detail=""):
        rows.append((area, check, status, detail))

    add("host", "platform", "INFO", platform.platform())
    try:
        with open("/proc/version", encoding="utf-8") as f:
            ver = f.read().strip()
        add("host", "WSL", "INFO", "yes" if "microsoft" in ver.lower() else "no")
    except OSError:
        add("host", "WSL", "INFO", "no /proc/version (not Linux)")
    try:
        with open("/etc/os-release", encoding="utf-8") as f:
            pretty = [ln.split("=", 1)[1].strip('"\n') for ln in f if ln.startswith("PRETTY_NAME=")]
        add("host", "distro", "INFO", pretty[0] if pretty else "unknown")
    except OSError:
        add("host", "distro", "INFO", "no /etc/os-release")
    add("host", "cpus", "INFO", str(os.cpu_count()))

    for tool in HOST_TOOLS:
        path = shutil.which(tool)
        if not path:
            add("tools", tool, "MISSING")
            continue
        if tool == "scp":  # scp has no version flag; presence is all we can verify
            add("tools", tool, "PASS", path)
            continue
        _, line = run([path, "-V" if tool == "ssh" else "--version"])
        add("tools", tool, "PASS", f"{path} :: {line}")

    if os.path.exists("/dev/kvm"):
        rw = os.access("/dev/kvm", os.R_OK | os.W_OK)
        add("virt", "/dev/kvm", "PASS" if rw else "FAIL", "read/write OK" if rw else "exists but no r/w access")
    else:
        add("virt", "/dev/kvm", "MISSING")

    qnx_host, qnx_target = os.environ.get("QNX_HOST"), os.environ.get("QNX_TARGET")
    add("qnx", "QNX_HOST", "INFO", qnx_host or "<unset>")
    add("qnx", "QNX_TARGET", "INFO", qnx_target or "<unset>")
    for var, val in (("QNX_HOST", qnx_host), ("QNX_TARGET", qnx_target)):
        if val:  # an env var is not proof: the directory must exist
            add("qnx", f"{var} dir", "PASS" if os.path.isdir(val) else "FAIL", val)

    qcc = shutil.which("qcc")
    if not qcc and qnx_host and os.path.isfile(os.path.join(qnx_host, "usr/bin/qcc")):
        qcc = os.path.join(qnx_host, "usr/bin/qcc")
    target_ok = False
    if qcc:
        rc, line = run([qcc, "-V"])
        add("qnx", "qcc -V", "PASS" if rc == 0 else "FAIL", f"{qcc} rc={rc} :: {line}")
        # Real compile of a trivial QNX program: the only acceptable proof.
        # A private temp directory: a fixed /tmp name could be pre-created or symlinked by another user.
        src = "#include <sys/neutrino.h>\nint main(void){return ChannelCreate(0) < 0;}\n"
        with tempfile.TemporaryDirectory(prefix="tf_envcheck_") as tmp:
            tmpc, tmpo = os.path.join(tmp, "probe.c"), os.path.join(tmp, "probe.out")
            with open(tmpc, "w", encoding="utf-8") as f:
                f.write(src)
            rc, line = run([qcc, "-Vgcc_ntox86_64", "-o", tmpo, tmpc], timeout=60)
            target_ok = rc == 0 and os.path.isfile(tmpo)
        add("qnx", "qcc -Vgcc_ntox86_64 compile+link", "PASS" if target_ok else "FAIL", line or f"rc={rc}")
    else:
        add("qnx", "qcc", "MISSING", "not on PATH and not under $QNX_HOST/usr/bin")

    mk = shutil.which("mkqnximage")
    add("qemu", "mkqnximage", "PASS" if mk else "MISSING", mk or "not on PATH (source the SDP environment script)")
    env_script = os.path.expanduser("~/qnx800/qnxsdp-env.sh")
    add("qnx", "~/qnx800/qnxsdp-env.sh", "PASS" if os.path.isfile(env_script) else "MISSING", env_script)

    if qnx_target:
        for h in QNX_HEADERS:
            p = os.path.join(qnx_target, h)
            add("qnx", h, "PASS" if os.path.isfile(p) else "MISSING", p)

    cands = [os.path.expanduser("~/qnx800"), "/opt/qnx800", os.path.expanduser("~/qnxprojects")]
    found = [c for c in cands if os.path.isdir(c)]
    add("qnx", "SDP install dirs", "INFO", ", ".join(found) if found else "none of: " + ", ".join(cands))

    if args.image:
        # Presence only: nothing here boots the image or validates its contents.
        add("qemu", "image", "PASS" if os.path.isfile(args.image) else "MISSING", args.image)
    else:
        add("qemu", "image", "SKIP", "no --image given")
    add("qemu", "guest boot", "NOT TESTED", "this probe never starts a guest")

    width = max(len(r[1]) for r in rows)
    for area, check, status, detail in rows:
        print(f"{area:6} {check:<{width}}  {status:8} {detail}")
    print(f"\nRESULT: {'QNX target build possible' if target_ok else 'HOST-ONLY (no working qcc)'}")
    return 0 if target_ok else 2


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # aqg: top-level boundary - report, never crash silently
        print(f"probe error: {exc}", file=sys.stderr)
        sys.exit(1)
