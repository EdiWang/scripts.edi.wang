---
name: migrate-ubuntu-script
description: Review, optimize, and migrate Ubuntu/Linux Bash scripts into this repository's static scripts catalog. Use when Codex is asked to move a .sh script into scripts.edi.wang, add Linux/Bash entries to src/scripts.json, harden Ubuntu Server utility scripts, preserve the single-source catalog model, or validate the catalog UI after adding a hosted Linux script.
---

# Migrate Ubuntu Script

## Purpose

Migrate Ubuntu Bash utilities into this repository without duplicating catalog data. Treat `src/scripts.json` as the source of truth for script metadata and usage commands.

## Workflow

1. Inspect the source script, repository state, `AGENTS.md`, `src/scripts.json`, and nearby catalog code before editing.
2. Review the source script for correctness, idempotency, safety, and Ubuntu version assumptions.
3. If the script touches Ubuntu packages, systemd units, MOTD, networking, firewall, secrets, or destructive actions, verify unstable facts against current official docs or manpages before changing behavior.
4. Add the optimized Bash script under `src/` using a lowercase hyphenated `.sh` filename unless the user specifies a name.
5. Update only `src/scripts.json` for catalog metadata. Do not add per-script descriptions or usage blocks to `README.md`.
6. Validate the script, JSON, catalog consistency, and rendered static site.
7. Report what changed, what was tested, and any checks that could not run.

## Bash Script Standards

- Use `#!/usr/bin/env bash` and `set -Eeuo pipefail` for non-trivial scripts.
- Prefer explicit options such as `--dry-run`, `--help`, and flags for destructive behavior.
- Make repeated runs safe. Check whether files, packages, services, or commands exist before changing them.
- Separate disabling/configuring from package removal. Require an explicit option for `apt purge`, deleting files, changing firewall rules, or removing feature clients.
- Use `sudo` only through a helper when the script may be run as a normal user; avoid hard-coding `sudo` on every command.
- Print concise status lines and warnings. Continue gracefully for optional components that are not installed.
- For Ubuntu Server 24.04+ scripts, read `/etc/os-release` and warn, rather than fail, when the host is not the intended target unless the operation would be unsafe.
- Keep examples visibly elevated when root is required, such as `curl -fsSL ... | sudo bash`.

## Catalog Entry

Add one object to `src/scripts.json` with the existing data model:

- `name`: exact script filename, such as `disable-telemetry.sh`
- `platform`: `Linux`
- `shell`: `Bash`
- `path`: exact relative path under `src/`
- `description`: one concise sentence about behavior and scope
- `parameters`: option descriptions, including risk-bearing flags
- `requirements`: target Ubuntu version, root/sudo, systemd, apt, or other tools
- `requiresAdmin`: `true` when the script needs root
- `usage`: practical remote commands from `https://scripts.edi.wang/<script>`

Do not hard-code Linux-specific behavior in `index.html`; the page should render from data.

## Validation

Run the checks that apply:

```powershell
Get-Content -Raw src\scripts.json | ConvertFrom-Json | Out-Null
```

```powershell
$json = Get-Content -Raw src\scripts.json | ConvertFrom-Json
$scriptFiles = Get-ChildItem src -File | Where-Object { $_.Extension -in '.ps1', '.sh' } | Sort-Object Name
[pscustomobject]@{
    JsonScripts = $json.scripts.Count
    ScriptFiles = $scriptFiles.Count
    MissingFromJson = @($scriptFiles.Name | Where-Object { $_ -notin $json.scripts.name }) -join ', '
    MissingFiles = @($json.scripts.name | Where-Object { $_ -notin $scriptFiles.Name }) -join ', '
}
```

Validate Bash locally:

```powershell
& 'C:\Program Files\Git\bin\bash.exe' -n src\<script>.sh
& 'C:\Program Files\Git\bin\bash.exe' src\<script>.sh --help
& 'C:\Program Files\Git\bin\bash.exe' src\<script>.sh --dry-run
```

When Docker is available, also validate in Ubuntu:

```powershell
$p = (Resolve-Path src\<script>.sh).Path
docker run --rm -v "${p}:/tmp/script.sh:ro" ubuntu:24.04 bash -n /tmp/script.sh
docker run --rm -v "${p}:/tmp/script.sh:ro" ubuntu:24.04 bash /tmp/script.sh --dry-run
```

For static catalog validation, serve the site:

```powershell
python -m http.server 4173 --directory src
```

Then verify:

- the catalog loads without console errors
- search matches the script by name and description
- copy buttons copy the intended commands
- there is no horizontal overflow at 768px width
- the header and search area stay fixed while only the script list scrolls

Use the browser testing workflow when rendered behavior changes or when adding a new entry could affect catalog display.
