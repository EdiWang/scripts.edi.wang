[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [string]$Root = "."
)

$ErrorActionPreference = "Continue"

$directoriesToDelete = @("bin", "obj", ".vs", "TestResults")
$fileExtensionsToDelete = @(".user", ".suo")

foreach ($dirName in $directoriesToDelete) {
    $dirs = Get-ChildItem -Path $Root -Recurse -Directory -Force -ErrorAction SilentlyContinue | `
        Where-Object { $_.Name -ieq $dirName }
    foreach ($dir in $dirs) {
        if ($PSCmdlet.ShouldProcess($dir.FullName, "Remove directory")) {
            Remove-Item $dir.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

foreach ($ext in $fileExtensionsToDelete) {
    $files = Get-ChildItem -Path $Root -Recurse -Force -Include "*$ext" -File -ErrorAction SilentlyContinue
    foreach ($file in $files) {
        if ($PSCmdlet.ShouldProcess($file.FullName, "Remove file")) {
            Remove-Item $file.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}

Write-Host "Cleanup completed for path: $(Resolve-Path $Root)"