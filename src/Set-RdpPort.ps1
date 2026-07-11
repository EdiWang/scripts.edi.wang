param(
    [Parameter(Mandatory=$true)]
    [int]$NewPort
)

# Check for administrator privileges
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Error "Please run this script as Administrator."
    exit 1
}

# Validate port range
if ($NewPort -lt 1 -or $NewPort -gt 65535) {
    Write-Error "Port number must be between 1 and 65535."
    exit 1
}

# Warn if using default port
if ($NewPort -eq 3389) {
    Write-Host "Note: You are still using the default RDP port 3389."
}

$regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp"
$regName = "PortNumber"

try {
    # Read current port
    $oldPort = (Get-ItemProperty -Path $regPath -Name $regName).$regName
    Write-Host "Current RDP port: $oldPort"

    # Update registry
    Set-ItemProperty -Path $regPath -Name $regName -Value $NewPort
    Write-Host "RDP port has been changed to: $NewPort"

    # Create firewall rule for the new port
    $ruleName = "Remote Desktop Custom Port $NewPort"

    # Create the rule only if it does not already exist
    if (-not (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule `
            -DisplayName $ruleName `
            -Direction Inbound `
            -Action Allow `
            -Protocol TCP `
            -LocalPort $NewPort `
            -Profile Any | Out-Null

        Write-Host "Inbound firewall rule created for TCP port $NewPort"
    } else {
        Write-Host "Firewall rule already exists: $ruleName"
    }

    Write-Host ""
    Write-Host "Done."
    Write-Host "Please note:"
    Write-Host "1. From now on, use IP:Port when connecting via Remote Desktop."
    Write-Host "   Example: 192.168.1.100:$NewPort"
    Write-Host "2. It is recommended to restart the computer, or restart the Remote Desktop service for the change to take effect."

} catch {
    Write-Error "Execution failed: $($_.Exception.Message)"
    exit 1
}
