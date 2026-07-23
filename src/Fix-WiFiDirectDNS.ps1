[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = "Medium")]
param(
    [string]$WiredInterfaceAlias,

    [ValidateRange(1, 9999)]
    [int]$WiredMetric = 5,

    [ValidateRange(1, 9999)]
    [int]$WirelessMetric = 50,

    [ValidateRange(1, 9999)]
    [int]$WiFiDirectMetric = 9000,

    [switch]$SkipWiredPriority,

    [switch]$SkipWirelessPriority,

    [switch]$SkipWiFiDirectFix
)

$ErrorActionPreference = "Stop"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-AdapterConfig {
    param(
        [Parameter(Mandatory = $true)]
        $Adapter
    )

    return @($script:ipConfigs | Where-Object { $_.InterfaceIndex -eq $Adapter.ifIndex } | Select-Object -First 1)
}

function Get-AdapterIpv4AddressText {
    param($Adapter)

    $config = Get-AdapterConfig -Adapter $Adapter
    $addresses = @($config.IPv4Address | ForEach-Object { $_.IPAddress })
    if ($addresses.Count -eq 0) {
        return "-"
    }

    return ($addresses -join ",")
}

function Get-AdapterGatewayText {
    param($Adapter)

    $config = Get-AdapterConfig -Adapter $Adapter
    $gateways = @()

    if ($config.IPv4DefaultGateway) {
        $gateways += @($config.IPv4DefaultGateway | ForEach-Object { $_.NextHop })
    }

    if ($config.IPv6DefaultGateway) {
        $gateways += @($config.IPv6DefaultGateway | ForEach-Object { $_.NextHop })
    }

    if ($gateways.Count -eq 0) {
        return "-"
    }

    return ($gateways -join ",")
}

function Test-HasDefaultGateway {
    param($Adapter)

    $config = Get-AdapterConfig -Adapter $Adapter
    return [bool]($config.IPv4DefaultGateway -or $config.IPv6DefaultGateway)
}

function Test-IsWiFiDirectAdapter {
    param($Adapter)

    $text = "$($Adapter.Name) $($Adapter.InterfaceDescription)"
    return ($Adapter.InterfaceDescription -like "Microsoft Wi-Fi Direct Virtual Adapter*" -or
        $text -match "(?i)Wi-?Fi Direct")
}

function Test-IsWirelessAdapter {
    param($Adapter)

    if (Test-IsWiFiDirectAdapter -Adapter $Adapter) {
        return $false
    }

    $text = "$($Adapter.Name) $($Adapter.InterfaceDescription)"
    return ($text -match "(?i)\bWi-?Fi\b|Wireless|WLAN|802\.11")
}

function Test-IsKnownNonWiredAdapter {
    param($Adapter)

    if (Test-IsWiFiDirectAdapter -Adapter $Adapter) {
        return $true
    }

    if (Test-IsWirelessAdapter -Adapter $Adapter) {
        return $true
    }

    $text = "$($Adapter.Name) $($Adapter.InterfaceDescription)"
    return ($text -match "(?i)Bluetooth|VPN|AnyConnect|GlobalProtect|WireGuard|Wintun|OpenVPN|TAP|TUN|Loopback|Teredo|Npcap|Default Switch|WSL|Docker|VirtualBox|VMware")
}

function Test-IsLikelyWiredInternetAdapter {
    param($Adapter)

    if ($Adapter.Status -ne "Up") {
        return $false
    }

    if (-not (Test-HasDefaultGateway -Adapter $Adapter)) {
        return $false
    }

    if (Test-IsKnownNonWiredAdapter -Adapter $Adapter) {
        return $false
    }

    return $true
}

function Show-AdapterChoices {
    param(
        [Parameter(Mandatory = $true)]
        [array]$Adapters
    )

    for ($i = 0; $i -lt $Adapters.Count; $i++) {
        $adapter = $Adapters[$i]
        $ipv4 = Get-AdapterIpv4AddressText -Adapter $adapter
        $gateway = Get-AdapterGatewayText -Adapter $adapter

        Write-Host ("[{0}] ifIndex {1} | {2} | {3} | IPv4 {4} | Gateway {5}" -f `
                ($i + 1), $adapter.ifIndex, $adapter.Name, $adapter.InterfaceDescription, $ipv4, $gateway)
    }

    Write-Host "[S] Skip wired priority"
}

function Select-WiredAdapter {
    param(
        [Parameter(Mandatory = $true)]
        [array]$Adapters,

        [Parameter(Mandatory = $true)]
        [string]$Reason
    )

    if ($Adapters.Count -eq 0) {
        Write-Warning "No candidate wired adapter was found."
        return $null
    }

    Write-Host ""
    Write-Host $Reason
    Write-Host "Select the wired Internet adapter to prioritize:"
    Show-AdapterChoices -Adapters $Adapters

    while ($true) {
        $choice = Read-Host "Enter a number, or S to skip"

        if ($choice -match "^(?i)s$") {
            return $null
        }

        $selectedNumber = 0
        if ([int]::TryParse($choice, [ref]$selectedNumber)) {
            if ($selectedNumber -ge 1 -and $selectedNumber -le $Adapters.Count) {
                return $Adapters[$selectedNumber - 1]
            }
        }

        Write-Host "Invalid selection."
    }
}

function Resolve-WiredAdapter {
    if ($WiredInterfaceAlias) {
        $matches = @($script:allAdapters | Where-Object { $_.Name -eq $WiredInterfaceAlias })
        if ($matches.Count -eq 0) {
            throw "No adapter was found with interface alias '$WiredInterfaceAlias'."
        }

        if ($matches.Count -gt 1) {
            return Select-WiredAdapter -Adapters $matches -Reason "Multiple adapters matched '$WiredInterfaceAlias'."
        }

        return $matches[0]
    }

    $likelyWired = @($script:allAdapters | Where-Object { Test-IsLikelyWiredInternetAdapter -Adapter $_ })
    if ($likelyWired.Count -eq 1) {
        Write-Host "Detected wired Internet adapter: $($likelyWired[0].Name), ifIndex: $($likelyWired[0].ifIndex)"
        return $likelyWired[0]
    }

    if ($likelyWired.Count -gt 1) {
        return Select-WiredAdapter -Adapters $likelyWired -Reason "Multiple likely wired Internet adapters were detected."
    }

    $defaultGatewayAdapters = @(
        $script:allAdapters |
            Where-Object { $_.Status -eq "Up" -and (Test-HasDefaultGateway -Adapter $_) -and -not (Test-IsWiFiDirectAdapter -Adapter $_) }
    )

    if ($defaultGatewayAdapters.Count -gt 0) {
        return Select-WiredAdapter -Adapters $defaultGatewayAdapters -Reason "No adapter could be confidently identified as wired."
    }

    $upAdapters = @($script:allAdapters | Where-Object { $_.Status -eq "Up" -and -not (Test-IsWiFiDirectAdapter -Adapter $_) })
    return Select-WiredAdapter -Adapters $upAdapters -Reason "No active default-gateway adapter was found."
}

function Invoke-NetworkChange {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Target,

        [Parameter(Mandatory = $true)]
        [string]$Action,

        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock
    )

    if ($PSCmdlet.ShouldProcess($Target, $Action)) {
        & $ScriptBlock
    }
}

function Set-AdapterInterfaceMetric {
    param(
        [Parameter(Mandatory = $true)]
        $Adapter,

        [Parameter(Mandatory = $true)]
        [int]$Metric,

        [switch]$IgnoreDefaultRoutes
    )

    foreach ($addressFamily in @("IPv4", "IPv6")) {
        $action = "Set $addressFamily interface metric to $Metric"
        if ($IgnoreDefaultRoutes) {
            $action += " and ignore default routes"
        }

        Invoke-NetworkChange -Target "$($Adapter.Name) ($addressFamily)" -Action $action -ScriptBlock {
            $params = @{
                InterfaceIndex  = $Adapter.ifIndex
                AddressFamily   = $addressFamily
                AutomaticMetric = "Disabled"
                InterfaceMetric = $Metric
            }

            if ($IgnoreDefaultRoutes) {
                $params.IgnoreDefaultRoutes = "Enabled"
            }

            Set-NetIPInterface @params
        }
    }
}

function Disable-AdapterDnsRegistration {
    param(
        [Parameter(Mandatory = $true)]
        $Adapter
    )

    Invoke-NetworkChange -Target $Adapter.Name -Action "Disable DNS registration" -ScriptBlock {
        Set-DnsClient -InterfaceIndex $Adapter.ifIndex -RegisterThisConnectionsAddress $false
    }
}

function Clear-AdapterDnsServers {
    param(
        [Parameter(Mandatory = $true)]
        $Adapter
    )

    foreach ($family in @("ipv4", "ipv6")) {
        Invoke-NetworkChange -Target "$($Adapter.Name) ($family DNS servers)" -Action "Clear DNS server list" -ScriptBlock {
            & netsh interface $family set dnsservers "name=$($Adapter.Name)" source=static address=none validate=no | Out-Null
            if ($LASTEXITCODE -ne 0) {
                throw "netsh failed to clear $family DNS servers for '$($Adapter.Name)'."
            }
        }
    }
}

if (-not (Test-IsAdministrator) -and -not $WhatIfPreference) {
    Write-Error "Please run this script as Administrator. Use -WhatIf only for a non-mutating preview."
    exit 1
}

$script:allAdapters = @(Get-NetAdapter)
$script:ipConfigs = @(Get-NetIPConfiguration)

if (-not $SkipWiFiDirectFix) {
    $wfdAdapters = @($script:allAdapters | Where-Object { Test-IsWiFiDirectAdapter -Adapter $_ })

    if ($wfdAdapters.Count -eq 0) {
        Write-Host "No Microsoft Wi-Fi Direct adapter was found."
    }

    foreach ($adapter in $wfdAdapters) {
        Write-Host "Fixing Wi-Fi Direct adapter: $($adapter.Name), ifIndex: $($adapter.ifIndex)"
        Set-AdapterInterfaceMetric -Adapter $adapter -Metric $WiFiDirectMetric -IgnoreDefaultRoutes
        Disable-AdapterDnsRegistration -Adapter $adapter
        Clear-AdapterDnsServers -Adapter $adapter
    }
}

$wiredAdapter = $null
if (-not $SkipWiredPriority) {
    $wiredAdapter = Resolve-WiredAdapter

    if ($wiredAdapter) {
        Write-Host "Prioritizing wired adapter: $($wiredAdapter.Name), ifIndex: $($wiredAdapter.ifIndex)"
        Set-AdapterInterfaceMetric -Adapter $wiredAdapter -Metric $WiredMetric
    }
    else {
        Write-Host "Skipped wired adapter priority."
    }
}

if (-not $SkipWirelessPriority -and $wiredAdapter) {
    $wirelessAdapters = @(
        $script:allAdapters |
            Where-Object { $_.Status -eq "Up" -and (Test-IsWirelessAdapter -Adapter $_) }
    )

    foreach ($adapter in $wirelessAdapters) {
        Write-Host "Lowering Wi-Fi adapter priority: $($adapter.Name), ifIndex: $($adapter.ifIndex)"
        Set-AdapterInterfaceMetric -Adapter $adapter -Metric $WirelessMetric
    }
}

Invoke-NetworkChange -Target "DNS client cache" -Action "Clear DNS cache" -ScriptBlock {
    Clear-DnsClientCache
}

Write-Host "Done."
