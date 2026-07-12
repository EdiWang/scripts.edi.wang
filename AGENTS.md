# AGENTS.md

This repository hosts Edi Wang's personal utility scripts and a static searchable catalog for them.

## Project Structure

- `src/` contains all static website files and hosted scripts.
- `src/index.html` is the catalog page.
- `src/styles.css` contains all page styling.
- `src/app.js` loads and renders script metadata.
- `src/scripts.json` is the single source of truth for script metadata, descriptions, requirements, parameters, and usage commands.
- `*.ps1` files in `src/` are the currently hosted Windows PowerShell scripts.

## Core Rule

Do not duplicate the script catalog in multiple places.

When adding, removing, or changing a script:

1. Update the actual script file under `src/`.
2. Update the corresponding entry in `src/scripts.json`.
3. Do not add per-script descriptions or usage blocks to `README.md`.

The README should describe the repository and maintenance workflow only. The user wants script data maintained in one place.

## Static Site Guidelines

- Keep the site framework-free. Do not add Bootstrap, Tailwind, or other UI frameworks.
- Keep CSS and JavaScript in separate files.
- Keep the visual style simple, flat, professional, and technical.
- Avoid shadows, gradients, decorative effects, or marketing-style layouts.
- Preserve the current app-like scrolling behavior: the header and search area stay fixed while only the script list scrolls.
- Support iPad-width and larger layouts. The minimum intended viewport width is 768px.

## Data Model Guidelines

`src/scripts.json` should remain easy to extend for future Linux scripts. Keep using explicit fields such as:

- `name`
- `platform`
- `shell`
- `path`
- `description`
- `parameters`
- `requirements`
- `requiresAdmin`
- `usage`

For new platforms or shells, add data entries instead of hard-coding behavior in `index.html`.

## Local Preview

Because the page loads JSON through `fetch`, preview it through a local web server:

```powershell
python -m http.server 4173 --directory src
```

Then open:

```text
http://localhost:4173/
```

## Validation Checklist

Before finishing changes, verify:

- `src/scripts.json` parses as valid JSON.
- Every hosted script file has a matching JSON entry when appropriate.
- The catalog loads without console errors.
- Search filters by script name and description.
- Copy buttons copy the intended command.
- The layout has no horizontal overflow at 768px width.
- The header and search area remain fixed while the script list scrolls.

Useful PowerShell checks:

```powershell
Get-Content -Raw src\scripts.json | ConvertFrom-Json | Out-Null
```

```powershell
$json = Get-Content -Raw src\scripts.json | ConvertFrom-Json
$scriptFiles = Get-ChildItem src -Filter *.ps1 | Sort-Object Name
[pscustomobject]@{
    JsonScripts = $json.scripts.Count
    PowerShellFiles = $scriptFiles.Count
    MissingFromJson = @($scriptFiles.Name | Where-Object { $_ -notin $json.scripts.name }) -join ', '
    MissingFiles = @($json.scripts.name | Where-Object { $_ -notin $scriptFiles.Name }) -join ', '
}
```

## Safety Notes

Some scripts may modify system settings, create firewall rules, delete files, delete remote resources, or export local secrets. Do not make scripts more destructive without clear user intent. When documenting usage commands, prefer examples that make elevated privileges and risk visible where relevant.
