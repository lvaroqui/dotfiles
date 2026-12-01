---
name: qemu-vm
description: Run shell commands inside a local, isolated Ubuntu VM (QEMU/KVM) instead of on the host. Use when a command could damage or pollute the host (installers, curl | sh scripts, system config, package installs, untrusted code, anything needing root), when the user asks to "try it in a VM" or "in a sandbox", or when a task needs a clean Ubuntu machine.
---

# QEMU sandbox VM

The `vm` script manages long-lived Ubuntu cloud-image VMs on this machine and runs commands in them over SSH.

```
VM=~/.claude/skills/qemu-vm/scripts/vm
```

## Workflow

1. Start the VM: `$VM up`
   - The first run downloads the Ubuntu image (~600 MB) and boots (~30-60 s). Use a 600000 ms timeout, or `run_in_background`.
   - Later runs reuse the disk and boot faster. If the VM already runs, `up` does nothing.
   - Add `--offline` to block all guest network access (no apt, no curl). Use it for untrusted code that does not need the network.
2. Run commands: `$VM exec '<shell command>'`
   - Pass the command as ONE quoted string. The guest runs it with bash, as user `claude`, in `/home/claude`.
   - `sudo` works without a password.
   - Every `exec` starts a new shell: `cd` and exported variables do not carry over. Chain with `&&`, or write a script.
   - The exit code and stdout/stderr of the guest command come back unchanged.
   - Pipe a local script in: `$VM exec 'bash -s' < script.sh`
   - For long commands, use `run_in_background` (the Bash tool stops after 10 minutes).
3. Move files:
   - `$VM push ./src /home/claude/src` copies from host to guest (directories work).
   - `$VM pull /home/claude/out.log ./out.log` copies from guest to host.
4. When done, leave the VM running unless the user asks to stop it. Stop it with `$VM down`; the disk keeps its changes.

## Other commands

- `$VM status` / `$VM list`: show the VM state and its SSH command.
- `$VM reset`: delete the disk and boot a clean VM. Use it when the guest is broken, or when a test needs a clean machine.
- `$VM destroy`: stop the VM and delete all its files.
- `$VM console`: show the serial console log. Read it when `up` fails.
- `$VM -n <name> ...`: use another VM, so several VMs can run side by side (for example one per task).
- Env vars, applied on create or start: `VM_MEM` (4G), `VM_CPUS` (4), `VM_DISK` (20G), `VM_RELEASE` (Ubuntu codename, default `noble`).

## Rules

- Run sandboxed work only through `$VM exec`. Never run the risky command on the host "to check" first.
- In normal mode, the guest can reach the internet AND the host's services through `10.0.2.2` (for example a local database on `10.0.2.2:5432`). Use `--offline` when this matters.
- `push` reads host files: only push what the task needs. Do not push secrets (`.env`, credentials, SSH keys).
- Tell the user which VM you used and whether you left it running.
- If `up` fails with "missing tools", ask the user to run `! sudo pacman -S qemu-base libisoburn`. Do not run sudo yourself.

## Files

- VM state (disk overlay, SSH key, console log): `~/.local/state/claude-vm/<name>/`
- Cached base images: `~/.cache/claude-vm/`. Do not delete a base image while a VM uses it: the VM disks are overlays on top of it.
