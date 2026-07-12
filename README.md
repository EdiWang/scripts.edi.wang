# Edi Wang Scripts

This repository collects personal utility scripts that can be hosted as static files and executed remotely when needed.

Most scripts are currently PowerShell scripts for Windows. Future Linux scripts can be added under `src` and exposed by the same static hosting pattern.

## Static Hosting

Deploy the files in [`src`](./src) to the root of the static website:

```text
https://scripts.edi.wang/<ScriptFile>
```

Example:

```powershell
irm https://scripts.edi.wang/Check-AppServiceCertificates.ps1 | iex
```

For scripts with parameters, either download and run the script:

```powershell
iwr https://scripts.edi.wang/Set-RdpPort.ps1 -OutFile .\Set-RdpPort.ps1
.\Set-RdpPort.ps1 -NewPort 3390
```

Or pass parameters through an inline script block:

```powershell
iex "& { $(irm https://scripts.edi.wang/Set-RdpPort.ps1) } -NewPort 3390"
```

Some scripts modify system settings, create firewall rules, delete files, delete GitHub Actions runs, or export saved passwords. Review the script content before running `iex`, and run an elevated PowerShell session when the script requires administrator privileges.

## Scripts

### `Check-AppServiceCertificates.ps1`

Checks SSL/TLS certificates configured for Azure App Service across all resource groups in the current Azure subscription. It groups certificates into expired, expiring soon, and valid categories, then prints recommendations.

Requirements:

- Azure CLI installed and available as `az`
- Authenticated Azure CLI session: `az login`
- Permission to list resource groups and App Service SSL settings

Parameters:

- `DaysThreshold`: number of days treated as "expiring soon"; default is `30`
- `SubscriptionId`: optional Azure subscription ID; uses the current subscription when omitted
- `Debug`: prints additional diagnostic output

Usage:

```powershell
irm https://scripts.edi.wang/Check-AppServiceCertificates.ps1 | iex
iex "& { $(irm https://scripts.edi.wang/Check-AppServiceCertificates.ps1) } -DaysThreshold 60"
iex "& { $(irm https://scripts.edi.wang/Check-AppServiceCertificates.ps1) } -SubscriptionId '<subscription-id>' -Debug"
```

### `Clean-GitHub-Action-Runs.ps1`

Deletes workflow runs for a selected GitHub Actions workflow in a repository. If `Repo`, `Token`, or `Workflow` is not provided, the script prompts interactively. When `Workflow` is omitted, it lists available workflows and lets you select one.

Requirements:

- GitHub personal access token with permission to read workflows and delete workflow runs for the target repository
- Repository name in `owner/repo` format

Parameters:

- `Repo`: GitHub repository, for example `ediwang/moonglade`
- `Token`: GitHub token
- `Workflow`: workflow ID or workflow file name

Usage:

```powershell
irm https://scripts.edi.wang/Clean-GitHub-Action-Runs.ps1 | iex
iex "& { $(irm https://scripts.edi.wang/Clean-GitHub-Action-Runs.ps1) } -Repo 'owner/repo' -Token 'ghp_xxx' -Workflow '123456'"
```

### `Cleanup-DotNet-Build.ps1`

Removes common local .NET and Visual Studio build artifacts under a target directory. It deletes directories named `bin`, `obj`, `.vs`, and `TestResults`, and files ending in `.user` or `.suo`.

Parameters:

- `Root`: root directory to clean; default is the current directory

Supports `-WhatIf` because the script uses `SupportsShouldProcess`.

Usage:

```powershell
irm https://scripts.edi.wang/Cleanup-DotNet-Build.ps1 | iex
iex "& { $(irm https://scripts.edi.wang/Cleanup-DotNet-Build.ps1) } -Root 'D:\Projects\MyApp' -WhatIf"
iex "& { $(irm https://scripts.edi.wang/Cleanup-DotNet-Build.ps1) } -Root 'D:\Projects\MyApp'"
```

### `Convert-Mov-To-MP4.ps1`

Converts all `.mov` files in the current directory to `.mp4` using `ffmpeg`, preserves the original creation and last-write timestamps, and deletes each source `.mov` after a successful conversion.

Requirements:

- `ffmpeg` available in `PATH`
- NVIDIA GPU/driver support for `h264_nvenc`, because the script encodes with `-c:v h264_nvenc`

Usage:

```powershell
cd D:\Videos
irm https://scripts.edi.wang/Convert-Mov-To-MP4.ps1 | iex
```

### `Enable-SQLExpress-Remote.ps1`

Enables remote access for SQL Server 2022 Express by starting SQL Server Browser, enabling TCP/IP for the `SQLEXPRESS` instance, setting TCP port `1433`, creating an inbound firewall rule, and restarting `MSSQL$SQLEXPRESS` and `SQLBrowser`.

Requirements:

- Run as Administrator
- SQL Server 2022 Express instance named `SQLEXPRESS`
- Windows Firewall cmdlets

Usage:

```powershell
irm https://scripts.edi.wang/Enable-SQLExpress-Remote.ps1 | iex
```

Client connection format after setup:

```text
<server-ip>\SQLExpress,1433
```

### `Export-WiFi-Password.ps1`

Exports saved Wi-Fi profile names and passwords from Windows to a CSV file by calling `netsh wlan show profile ... key=clear`.

Parameters:

- `OutputFile`: output CSV path; default is `wifi_list.csv`

Usage:

```powershell
irm https://scripts.edi.wang/Export-WiFi-Password.ps1 | iex
iex "& { $(irm https://scripts.edi.wang/Export-WiFi-Password.ps1) } -OutputFile 'D:\Temp\wifi_list.csv'"
```

### `Fix-WiFiDirectDNS.ps1`

Adjusts Microsoft Wi-Fi Direct Virtual Adapter network settings to reduce DNS/default-route interference. It sets high interface metrics, ignores default routes, disables DNS registration, clears DNS servers for Wi-Fi Direct adapters, optionally prioritizes a wired adapter named `vEthernet (External Realtek 2.5GbE)`, and clears the DNS client cache.

Requirements:

- Run as Administrator
- Windows networking cmdlets

Usage:

```powershell
irm https://scripts.edi.wang/Fix-WiFiDirectDNS.ps1 | iex
```

### `Set-RdpPort.ps1`

Changes the Windows Remote Desktop port by updating the RDP registry value and creating an inbound firewall rule for the new TCP port.

Requirements:

- Run as Administrator
- Restart the computer or Remote Desktop service for the change to fully take effect

Parameters:

- `NewPort`: required TCP port, from `1` to `65535`

Usage:

```powershell
iex "& { $(irm https://scripts.edi.wang/Set-RdpPort.ps1) } -NewPort 3390"
```

After changing the port, connect using:

```text
<server-ip>:3390
```

### `Setup-ARR.ps1`

Downloads and silently installs the IIS Application Request Routing module MSI, then removes the downloaded installer from the temp directory.

Requirements:

- Run as Administrator
- Internet access to download the Microsoft MSI
- IIS should already be installed or prepared for ARR usage

Usage:

```powershell
irm https://scripts.edi.wang/Setup-ARR.ps1 | iex
```

### `Setup-IIS-WS.ps1`

Installs IIS and selected Windows Server web features using `Install-WindowsFeature`, including the IIS web server role, management console, dynamic compression, and several security-related IIS features.

Requirements:

- Run as Administrator
- Windows Server with the `ServerManager` module

Usage:

```powershell
irm https://scripts.edi.wang/Setup-IIS-WS.ps1 | iex
```

### `Setup-SSH-WS-PS7.ps1`

Installs and enables the OpenSSH Server Windows capability, starts `sshd`, sets it to start automatically, creates the inbound firewall rule for TCP port `22` when missing, and configures PowerShell 7 as the default OpenSSH shell.

Requirements:

- Run as Administrator
- Windows Server or Windows with OpenSSH Server capability
- PowerShell 7 installed at `C:\Program Files\PowerShell\7\pwsh.exe`

Usage:

```powershell
irm https://scripts.edi.wang/Setup-SSH-WS-PS7.ps1 | iex
```

### `Setup-URL-Rewrite.ps1`

Downloads and silently installs the IIS URL Rewrite module MSI, then removes the downloaded installer from the temp directory.

Requirements:

- Run as Administrator
- Internet access to download the Microsoft MSI
- IIS should already be installed or prepared for URL Rewrite usage

Usage:

```powershell
irm https://scripts.edi.wang/Setup-URL-Rewrite.ps1 | iex
```

### `UWP-Pass-Proxy.ps1`

Adds loopback exemptions for all Windows AppContainer/UWP packages under the current user's AppContainer registry mappings. This is useful when UWP apps need to access a local proxy or local network debugging endpoint.

Requirements:

- Windows with `CheckNetIsolation.exe`

Usage:

```powershell
irm https://scripts.edi.wang/UWP-Pass-Proxy.ps1 | iex
```
