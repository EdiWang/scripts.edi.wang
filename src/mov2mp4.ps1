Get-ChildItem -Filter *.mov | ForEach-Object {
    $movFile = $_.FullName
    $mp4File = [System.IO.Path]::ChangeExtension($movFile, ".mp4")
    $creationTime = $_.CreationTime
    $lastWriteTime = $_.LastWriteTime

    Write-Host "Processing：$movFile -> $mp4File"

    ffmpeg -hide_banner -loglevel error -y -i "$movFile" -c:v h264_nvenc -preset fast -b:v 5M -c:a aac -b:a 128k "$mp4File"

    if (Test-Path "$mp4File") {
        (Get-Item "$mp4File").CreationTime = $creationTime
        (Get-Item "$mp4File").LastWriteTime = $lastWriteTime

        Remove-Item "$movFile"

        Write-Host "Completed: $movFile"
    } else {
        Write-Warning "Fucked up: $movFile"
    }
}
