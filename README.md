# Edi Wang Scripts

This repository collects personal utility scripts that can be hosted as static files and executed remotely when needed.

The static site in [`src`](./src) provides a searchable script catalog. Script metadata, descriptions, requirements, parameters, and usage commands are maintained in one place: [`src/scripts.json`](./src/scripts.json).

## Static Hosting

Deploy the files in [`src`](./src) to the root of the static website:

```text
https://scripts.edi.wang/
```

Individual scripts are served from the same root:

```text
https://scripts.edi.wang/<ScriptFile>
```

## Maintenance

When adding or updating a script:

1. Put the script file under [`src`](./src).
2. Add or update the script entry in [`src/scripts.json`](./src/scripts.json).
3. Keep the homepage code unchanged unless the catalog behavior or layout needs to change.

The catalog data model includes platform and shell fields so Windows PowerShell scripts and future Linux scripts can share the same listing format.

## Local Preview

Because the homepage loads `scripts.json` with `fetch`, preview it through a local web server instead of opening `index.html` directly:

```powershell
python -m http.server 4173 --directory src
```

Then open:

```text
http://localhost:4173/
```

## Safety

Some scripts may modify system settings, create firewall rules, delete files, delete remote resources, or export local secrets. Review script content before running remote commands, and use an elevated shell only when a script requires administrator privileges.
