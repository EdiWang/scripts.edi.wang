$wfdAdapters = Get-NetAdapter |
    Where-Object { $_.InterfaceDescription -like "Microsoft Wi-Fi Direct Virtual Adapter*" }

foreach ($adapter in $wfdAdapters) {
    Write-Host "Fixing Wi-Fi Direct adapter: $($adapter.Name), ifIndex: $($adapter.ifIndex)"

    Set-NetIPInterface -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 `
        -AutomaticMetric Disabled `
        -InterfaceMetric 9000 `
        -IgnoreDefaultRoutes Enabled

    Set-NetIPInterface -InterfaceIndex $adapter.ifIndex -AddressFamily IPv6 `
        -AutomaticMetric Disabled `
        -InterfaceMetric 9000 `
        -IgnoreDefaultRoutes Enabled

    Set-DnsClient -InterfaceIndex $adapter.ifIndex `
        -RegisterThisConnectionsAddress $false

    netsh interface ipv4 set dnsservers name="$($adapter.Name)" source=static address=none validate=no
    netsh interface ipv6 set dnsservers name="$($adapter.Name)" source=static address=none validate=no
}

# 固定有线网络优先级
$wired = Get-NetAdapter |
    Where-Object { $_.Name -eq "vEthernet (External Realtek 2.5GbE)" }

if ($wired) {
    Set-NetIPInterface -InterfaceIndex $wired.ifIndex -AddressFamily IPv4 `
        -AutomaticMetric Disabled `
        -InterfaceMetric 5

    Set-NetIPInterface -InterfaceIndex $wired.ifIndex -AddressFamily IPv6 `
        -AutomaticMetric Disabled `
        -InterfaceMetric 5
}

Clear-DnsClientCache

Write-Host "Done."