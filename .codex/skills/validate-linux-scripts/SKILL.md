---
name: validate-linux-scripts
description: Validate new or changed Bash/Linux utility scripts in this repository with evidence-driven testing. Use when Codex adds or changes a Linux script and must prove it works through static checks, Docker-based tests, and, when real host behavior is required, an ephemeral Azure Ubuntu 24.04 B1ms VM.
---

# Validate Linux Scripts

## Overview

Use this workflow after adding or changing any Linux script under `src/`. The goal is not just "the script exits 0"; prove the script's documented behavior with the cheapest environment that can faithfully exercise it.

Prefer Docker for fast checks. Use Azure only when the script depends on behavior that containers cannot represent reliably, such as systemd service management, kernel/network tuning, block devices, SSH daemon logs, firewall state, boot persistence, or cloud VM metadata.

## Validation Plan

Before running tests, classify the script by behavior:

- **Pure/userland**: parsing logs, printing health summaries, reading files, formatting output. Docker is usually enough.
- **Package/install**: apt repositories, package installation, command availability. Docker can test most paths, but Azure is better when service startup matters.
- **Service/systemd**: `systemctl`, `journalctl`, `timedatectl`, daemon restarts, enable-on-boot. Use Azure for final proof.
- **Kernel/network/firewall**: `sysctl`, modules, routing, ports, UFW/iptables, SSH settings. Use Azure for final proof, and avoid locking yourself out.
- **Disk/filesystem/cloud VM**: partitions, mounts, `/etc/fstab`, Azure data disks. Use Azure with disposable disks.
- **Docker host operations**: Docker Engine install, compose helpers, pruning, volume backups. Use an isolated VM or clearly disposable Docker host.
- **Destructive or risky**: deletion, pruning, credential export, security changes. Require dry-run tests first and constrain real tests to disposable resources.

Write down the chosen plan in your working notes: what can be tested in Docker, what needs Azure, and what evidence will prove success.

## Repository Checks

Run these for every script change:

```powershell
& 'C:\Program Files\Git\usr\bin\bash.exe' -n src\<script>.sh
Get-Content -Raw src\scripts.json | ConvertFrom-Json | Out-Null
```

Check the catalog contract:

- Every hosted `.sh` file that should appear in the catalog has a `src/scripts.json` entry.
- JSON `name` and `path` match the actual filename case-sensitively.
- `parameters`, `requirements`, `requiresAdmin`, and `usage` match actual script behavior.
- Dangerous examples prefer `--dry-run`, preview, or explicit confirmation where possible.

## Docker Validation

Use Docker first for repeatable validation:

```powershell
docker pull ubuntu:24.04
$src = (Resolve-Path src).Path
docker run --rm -v "${src}:/scripts:ro" ubuntu:24.04 bash -n /scripts/<script>.sh
docker run --rm -v "${src}:/scripts:ro" ubuntu:24.04 bash /scripts/<script>.sh --help
```

Then test meaningful paths based on the script:

- For dry-run capable scripts, run at least one default dry-run and one custom-parameter dry-run.
- For parsers, mount realistic sample input and verify output contains expected summaries.
- For installers, run in a disposable container and verify installed commands, files, or package state.
- For scripts that require root, run the Docker test as root and also check non-root failure or warning behavior when useful.
- For scripts that intentionally reject containers, verify the error is clear and safe.

Docker is insufficient when the result depends on a real init system, boot persistence, VM networking, cloud disks, or kernel state blocked by container isolation. In those cases, Docker results are only preliminary.

## Azure VM Validation

Use a disposable Azure VM when real host behavior is required.

Create everything inside one timestamped resource group. Use `Standard_B1ms`, Ubuntu 24.04 LTS, `Standard_LRS`, and a temporary SSH key unless the script needs a different shape.

Example:

```powershell
$suffix = Get-Date -Format 'yyyyMMddHHmmss'
$rg = "rg-codex-linux-script-test-$suffix"
$vm = "vm-script-test-$suffix"
$location = "eastus"
$user = "codexuser"
$keyPath = Join-Path $env:TEMP "codex-linux-script-test-$suffix"

ssh-keygen -t ed25519 -N '' -f $keyPath -C "codex-linux-script-test-$suffix"
az group create --name $rg --location $location
az vm create --resource-group $rg --name $vm --location $location --image "Canonical:ubuntu-24_04-lts:server:latest" --size "Standard_B1ms" --admin-username $user --ssh-key-values "$keyPath.pub" --public-ip-sku Standard --nsg-rule SSH --security-type Standard --storage-sku Standard_LRS
```

Prefer `scp` + `ssh` for script execution so argument handling matches real usage:

```powershell
scp -i $keyPath -o StrictHostKeyChecking=no src\<script>.sh "${user}@${ip}:/tmp/"
ssh -i $keyPath -o StrictHostKeyChecking=no "${user}@${ip}" "sudo bash /tmp/<script>.sh <args>"
```

Use `az vm run-command` only when SSH is not appropriate.

## Evidence Patterns

Choose evidence that matches the script's promise. Do not rely only on stdout.

- **File writes**: `test -f`, `cat`, permissions, owner, checksum, exact content.
- **Package install**: `dpkg -l`, `apt-cache policy`, `command -v`, `--version`.
- **Service behavior**: `systemctl is-active`, `systemctl is-enabled`, `journalctl -u`, restart result.
- **Time/locale/host settings**: relevant `timedatectl`, `localectl`, `hostnamectl`, or config files.
- **Network/ports/firewall**: `ss -tulpn`, `ip route`, `resolvectl`, `ufw status`, `iptables`/`nft`, remote connection probe.
- **SSH changes**: `sshd -t`, active SSH service, a new SSH connection before closing the old one, relevant auth logs.
- **Kernel/sysctl/modules**: `sysctl -n`, `lsmod`, `/etc/sysctl.d/*`, `/etc/modules-load.d/*`.
- **Disk/mount**: `lsblk`, `blkid`, `findmnt`, `/etc/fstab`, reboot or remount test when persistence matters.
- **Docker/compose**: `docker version`, `docker compose version`, container state, volume/file backup contents.
- **Log/audit scripts**: generated fixture logs plus real system logs when available.
- **Cleanup scripts**: fixture directories/resources and before/after inventory.

For each script, test at least:

- `--help` or usage output.
- Invalid argument handling.
- Dry-run/preview path if present.
- Default path.
- One important non-default parameter path.
- Idempotency when the script is expected to be re-runnable.

## Safety Rules

- Use disposable Docker containers or disposable Azure resource groups for real changes.
- Avoid running destructive scripts against the workstation or existing cloud resources.
- Do not make remote access changes without a recovery path; for SSH changes, keep an existing session open and verify a new session works.
- For deletion/prune scripts, create fixture resources and verify only those resources are affected.
- For scripts involving secrets, use fake fixtures or disposable credentials, and do not print real secrets in final output.

## Cleanup

Always clean up test resources:

```powershell
az group delete --name $rg --yes --no-wait
az group wait --name $rg --deleted
az group exists --name $rg
```

Remove temporary Docker containers/images and temporary SSH keys. If local policy blocks deletion, zero out the files and report that explicitly.

Confirm:

- No test containers are running.
- No temporary Azure resource group remains.
- No local dev server or long-running validation process remains.
- `git status --short` reflects only intended repository changes.

## Reporting

Report concisely:

- Scripts validated.
- Environments used and why: local, Docker, systemd container, Azure VM.
- The exact behavior paths tested.
- Key evidence observed.
- Bugs found and fixes made.
- Cleanup status.
- Any gaps or paths not tested, with the reason.
