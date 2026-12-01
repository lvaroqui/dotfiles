#!/usr/bin/env python3
"""Print system memory and a curated per-group breakdown of what holds it, as JSON.

Usage: mem-hogs.py [summary]

Memory per process is resident + swapped (VmRSS + VmSwap), so shared pages
count once per process; good enough to spot hogs.

Groups, in claim order:
  dev  - a `pnpm|npm|yarn|bun [run] dev` tree, labelled by its directory
  lsp  - one rust-analyzer per workspace, labelled by its directory
  vm   - one QEMU process per VM, labelled by its -name (always shown)
  app  - everything else, summed per executable (firefox, code, claude, ...)

A group has either `pids` (the widget sends them SIGTERM) or a `stop` command
(the widget runs it), or neither when it cannot be stopped from the widget.
"""
import json
import os
import re
import sys

HOME = os.path.expanduser("~")
DEV_RE = re.compile(r"(^|/)(pnpm|npm|yarn|bun)( run)? dev\b")
QEMU_NAME_RE = re.compile(r" -name (?:guest=)?([^ ,]+)")
QEMU_SMP_RE = re.compile(r" -smp (?:cpus=)?(\d+)")
QEMU_MEM_RE = re.compile(r" -m (?:size=)?(\w+)")
# The qemu-vm Claude skill names its VMs claude-vm-<name>
CLAUDE_VM_PREFIX = "claude-vm-"
VM_SCRIPT = os.path.join(HOME, ".claude/skills/qemu-vm/scripts/vm")
MIN_GROUP_KB = 150 * 1024
MAX_GROUPS = 12
APP_NAMES = {
    "code": "VS Code",
    "firefox": "Firefox",
    "slack": "Slack",
    "spotify": "Spotify",
    "claude": "Claude Code",
    "qs": "DankMaterialShell",
    "quickshell": "DankMaterialShell",
    "ghostty": "Ghostty",
}


def meminfo():
    info = {}
    with open("/proc/meminfo") as f:
        for line in f:
            key, value = line.split(":", 1)
            info[key] = int(value.split()[0])
    return {
        "memTotal": info["MemTotal"],
        "memUsed": info["MemTotal"] - info["MemAvailable"],
        "swapTotal": info["SwapTotal"],
        "swapUsed": info["SwapTotal"] - info["SwapFree"],
    }


def short_path(path):
    return "~" + path[len(HOME):] if path.startswith(HOME) else path


def read_procs():
    procs = {}
    uid = os.getuid()
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        pid = int(entry)
        base = f"/proc/{pid}"
        try:
            fields = {}
            with open(f"{base}/status") as f:
                for line in f:
                    key, _, value = line.partition(":")
                    fields[key] = value.strip()
            if int(fields["Uid"].split()[0]) != uid or "VmRSS" not in fields:
                continue  # other users' processes and kernel threads
            with open(f"{base}/cmdline", "rb") as f:
                cmdline = f.read().replace(b"\0", b" ").decode(errors="replace").strip()
            try:
                exe_path = os.readlink(f"{base}/exe").removesuffix(" (deleted)")
                # Claude Code installs as ~/.local/share/claude/versions/<version>
                exe = "claude" if "/claude/versions/" in exe_path else os.path.basename(exe_path)
            except OSError:
                exe = fields["Name"]
            try:
                cwd = os.readlink(f"{base}/cwd")
            except OSError:
                cwd = ""
        except (OSError, KeyError, ValueError):
            continue  # process exited while reading
        procs[pid] = {
            "pid": pid,
            "ppid": int(fields["PPid"]),
            "name": fields["Name"],
            "exe": exe,
            "cmdline": cmdline,
            "cwd": cwd,
            "kb": int(fields["VmRSS"].split()[0]) + int(fields.get("VmSwap", "0 kB").split()[0]),
            "swapKb": int(fields.get("VmSwap", "0 kB").split()[0]),
        }
    return procs


def tree(procs, children, root):
    stack, out = [root], []
    while stack:
        pid = stack.pop()
        out.append(pid)
        stack.extend(children.get(pid, []))
    return out


def proc_label(p):
    cmd = p["cmdline"]
    if "sst" in cmd and " dev" in cmd:
        return "sst"
    if p["name"].startswith("next-server"):
        return "next"
    return p["exe"] if p["exe"] not in ("node", "python", "python3") else p["name"]


def fmt_kb(kb):
    gb = kb / 1024 / 1024
    return f"{gb:.1f}G" if gb >= 1 else f"{kb // 1024}M"


def groups(procs):
    children = {}
    for p in procs.values():
        children.setdefault(p["ppid"], []).append(p["pid"])

    claimed = set()
    result = []

    def add(kind, title, pids, detail="", killable=True, stop=None):
        pids = [pid for pid in pids if pid not in claimed]
        claimed.update(pids)
        members = [procs[pid] for pid in pids]
        result.append({
            "kind": kind,
            "title": title,
            "detail": detail,
            "kb": sum(m["kb"] for m in members),
            "swapKb": sum(m["swapKb"] for m in members),
            "count": len(members),
            "pids": pids if killable else [],
            "stop": stop or [],
        })
        return members

    def is_dev(p):
        return bool(DEV_RE.search(p["cmdline"]))

    for p in sorted(procs.values(), key=lambda p: p["pid"]):
        parent = procs.get(p["ppid"])
        if p["pid"] in claimed or not is_dev(p) or (parent and is_dev(parent)):
            continue
        members = add("dev", "Dev env", tree(procs, children, p["pid"]))
        top = sorted(members, key=lambda m: -m["kb"])[:3]
        result[-1]["detail"] = short_path(p["cwd"]) + " · " + ", ".join(
            f"{proc_label(m)} {fmt_kb(m['kb'])}" for m in top)

    for p in sorted(procs.values(), key=lambda p: p["pid"]):
        if p["pid"] in claimed or p["exe"] != "rust-analyzer":
            continue
        add("lsp", "rust-analyzer", tree(procs, children, p["pid"]), short_path(p["cwd"]))

    for p in sorted(procs.values(), key=lambda p: p["pid"]):
        if p["pid"] in claimed or not p["exe"].startswith("qemu-system"):
            continue
        cmd = " " + p["cmdline"]
        name = QEMU_NAME_RE.search(cmd)
        name = name.group(1) if name else ""
        smp, mem = QEMU_SMP_RE.search(cmd), QEMU_MEM_RE.search(cmd)
        detail = " · ".join(filter(None, [
            f"{smp.group(1)} CPUs" if smp else "",
            # QEMU reads a plain number as MiB
            f"{mem.group(1)}{'M' if mem.group(1).isdigit() else ''} assigned" if mem else "",
        ]))
        if name.startswith(CLAUDE_VM_PREFIX):
            # Shuts the guest down cleanly instead of killing QEMU
            vm = name[len(CLAUDE_VM_PREFIX):]
            add("vm", f"VM {vm}", [p["pid"]], "Claude VM · " + detail, killable=False,
                stop=[VM_SCRIPT, "-n", vm, "down"])
        else:
            add("vm", f"QEMU {name}".strip(), [p["pid"]], detail, killable=False)

    tsservers = [p["pid"] for p in procs.values()
                 if p["pid"] not in claimed and "tsserver.js" in p["cmdline"]]
    if tsservers:
        add("app", "TypeScript servers", tsservers, f"{len(tsservers)} tsserver processes", killable=False)

    by_app = {}
    for p in procs.values():
        if p["pid"] not in claimed:
            by_app.setdefault(p["exe"], []).append(p["pid"])
    for exe, pids in by_app.items():
        add("app", APP_NAMES.get(exe, exe), pids, f"{len(pids)} processes" if len(pids) > 1 else "", killable=False)

    result = [g for g in result if g["kb"] >= MIN_GROUP_KB or g["kind"] == "vm"]
    result.sort(key=lambda g: -g["kb"])
    return result[:MAX_GROUPS]


def main():
    out = meminfo()
    if sys.argv[1:] != ["summary"]:
        out["groups"] = groups(read_procs())
    json.dump(out, sys.stdout)


if __name__ == "__main__":
    main()
