# PowerShell script to enable remote access to SQL Server 2022 Express

# Run this script as an Administrator

# Step 1: Set SQL Server Browser service to start automatically and start the service
Write-Host "Setting SQL Server Browser service to Automatic and starting the service..."
Set-Service 'SQLBrowser' -StartupType Automatic
Start-Service 'SQLBrowser'

# Step 2: Enable TCP/IP protocol for SQL Server
Write-Host "Enabling TCP/IP protocol for SQL Server..."
try {
    # Method 1: Try using SqlServer PowerShell module if available
    if (Get-Module -ListAvailable -Name SqlServer) {
        Import-Module SqlServer -ErrorAction SilentlyContinue
        
        # Enable TCP/IP using SQL Server cmdlets
        $instance = "MSSQLSERVER\SQLEXPRESS"
        Enable-SqlTcpProtocol -ServerInstance $instance -ErrorAction Stop
        Write-Host "TCP/IP protocol enabled successfully using SqlServer module."
    }
    else {
        # Method 2: Enable via registry (more reliable)
        Write-Host "SqlServer module not found. Enabling TCP/IP via registry..."
        $regPath = "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL16.SQLEXPRESS\MSSQLServer\SuperSocketNetLib\Tcp"
        
        # Enable TCP/IP protocol
        Set-ItemProperty -Path $regPath -Name Enabled -Value 1 -ErrorAction Stop
        
        # Also enable for specific IP configurations
        $ipAllPath = "$regPath\IPAll"
        if (Test-Path $ipAllPath) {
            Set-ItemProperty -Path $ipAllPath -Name Enabled -Value 1 -ErrorAction SilentlyContinue
        }
        
        Write-Host "TCP/IP protocol enabled successfully via registry."
    }
}
catch {
    Write-Host "Primary method failed. Trying alternative approach..."
    
    # Method 3: Alternative registry approach
    try {
        $protocolPath = "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL16.SQLEXPRESS\MSSQLServer\SuperSocketNetLib\Tcp"
        
        # Ensure the protocol is enabled
        if (Test-Path $protocolPath) {
            Set-ItemProperty -Path $protocolPath -Name Enabled -Value 1
            Write-Host "TCP/IP protocol enabled via alternative registry method."
        }
        else {
            Write-Host "Warning: Could not find SQL Server TCP/IP registry path. Manual configuration may be required."
        }
    }
    catch {
        Write-Host "Error: Unable to enable TCP/IP protocol automatically."
        Write-Host "Please enable TCP/IP manually using SQL Server Configuration Manager."
        Write-Host "Error details: $($_.Exception.Message)"
    }
}

Write-Host "Note: SQL Server service restart will be required for changes to take effect."

# Step 3: Set the TCP Port for IPAll to 1433
Write-Host "Setting the TCP Port for IPAll to 1433..."
$regPath = "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL16.SQLEXPRESS\MSSQLServer\SuperSocketNetLib\Tcp\IPAll"
Set-ItemProperty -Path $regPath -Name TcpPort -Value "1433"
Set-ItemProperty -Path $regPath -Name TcpDynamicPorts -Value ""

# Step 4: Create a firewall rule to allow TCP port 1433
Write-Host "Creating a firewall rule for TCP port 1433..."
New-NetFirewallRule -DisplayName "SQL Server Remote Access" -Direction Inbound -Protocol TCP -LocalPort 1433 -Action Allow

Write-Host "SQL Server Express should now accept remote connections."

Restart-Service 'MSSQL$SQLEXPRESS'
Restart-Service 'SQLBrowser'

# Client connection:
# - IP\SQLExpress,1433
# - Trust server certificate

# GUI Refer
# https://www.apesoftware.com/calibration-control/help/sql-remote-connections
