# Define URL and destination file
$url = "https://download.microsoft.com/download/1/2/8/128E2E22-C1B9-44A4-BE2A-5859ED1D4592/rewrite_amd64_en-US.msi"
$destination = "$env:TEMP\rewrite_amd64_en-US.msi"

# Download the MSI
Write-Output "Downloading URL Rewrite Module..."
Invoke-WebRequest -Uri $url -OutFile $destination

# Install the MSI silently
Write-Output "Installing URL Rewrite Module..."
Start-Process msiexec.exe -ArgumentList "/i `"$destination`" /quiet /norestart" -Wait

Write-Output "Installation completed!"

# Optionally, remove the MSI file after installation
Remove-Item $destination