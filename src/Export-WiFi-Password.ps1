param(
    [string]$OutputFile = "wifi_list.csv"
)

# Get all saved WiFi profile names
$profiles = netsh wlan show profiles | Select-String "All User Profile" | ForEach-Object {
    ($_ -split ":")[1].Trim()
}

# Prepare an array to store results
$wifiList = @()

# Loop through each profile, get the password, and add to the array
foreach ($profile in $profiles) {
    $profileInfo = netsh wlan show profile name="$profile" key=clear
    $passwordLine = $profileInfo | Select-String "Key Content"
    if ($passwordLine) {
        $password = ($passwordLine -split ":")[1].Trim()
    } else {
        $password = "Password not found or open network"
    }
    $wifiList += [PSCustomObject]@{
        SSID     = $profile
        Password = $password
    }
}

# Export the results to a CSV file
$wifiList | Export-Csv -Path $OutputFile -NoTypeInformation -Encoding UTF8

Write-Host "WiFi SSIDs and passwords have been exported to $OutputFile"
