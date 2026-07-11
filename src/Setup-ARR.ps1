# Define URL and destination file
$url = "https://download.microsoft.com/download/E/9/8/E9849D6A-020E-47E4-9FD0-A023E99B54EB/requestRouter_amd64.msi"
$destination = "$env:TEMP\requestRouter_amd64.msi"

# Download the MSI
Write-Output "Downloading Application Request Routing Module..."
Invoke-WebRequest -Uri $url -OutFile $destination

# Install the MSI silently
Write-Output "Installing Application Request Routing Module..."
Start-Process msiexec.exe -ArgumentList "/i `"$destination`" /quiet /norestart" -Wait

Write-Output "Installation completed!"

# Optionally, remove the MSI file after installation
Remove-Item $destination