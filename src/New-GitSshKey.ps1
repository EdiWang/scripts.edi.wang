[CmdletBinding()]
param(
    [string]$Email,
    [string]$KeyName = "id_ed25519_gitlab",
    [string]$GitHost = "gitlab.com",
    [switch]$UsePassphrase,
    [switch]$NoClipboard,
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-ExistingCommandPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CommandName,

        [string[]]$FallbackPaths = @()
    )

    $command = Get-Command $CommandName -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    foreach ($path in $FallbackPaths) {
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            return $path
        }
    }

    return $null
}

function Normalize-GitHost {
    param(
        [Parameter(Mandatory = $true)]
        [string]$HostName
    )

    $normalized = $HostName.Trim()
    $normalized = $normalized -replace "^ssh://", ""
    $normalized = $normalized -replace "^https?://", ""
    $normalized = $normalized.TrimEnd("/")

    if ($normalized.Contains("/")) {
        $normalized = $normalized.Split("/")[0]
    }

    if ($normalized.Contains("@")) {
        $normalized = $normalized.Split("@")[-1]
    }

    if ($normalized.Contains(":")) {
        $normalized = $normalized.Split(":")[0]
    }

    return $normalized
}

function ConvertFrom-SecureStringToPlainText {
    param(
        [Parameter(Mandatory = $true)]
        [securestring]$SecureString
    )

    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureString)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function Read-KeyPassphrase {
    $first = Read-Host "Enter passphrase for the SSH key" -AsSecureString
    $second = Read-Host "Enter same passphrase again" -AsSecureString

    $firstPlain = ConvertFrom-SecureStringToPlainText -SecureString $first
    $secondPlain = ConvertFrom-SecureStringToPlainText -SecureString $second

    if ($firstPlain -ne $secondPlain) {
        throw "Passphrases do not match."
    }

    return $firstPlain
}

function Show-PublicKey {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PublicKeyPath,

        [Parameter(Mandatory = $true)]
        [string]$HostName,

        [switch]$SkipClipboard
    )

    $publicKey = (Get-Content -LiteralPath $PublicKeyPath -Raw).Trim()

    Write-Host ""
    Write-Host "Public key file: $PublicKeyPath"
    Write-Host ""
    Write-Output $publicKey
    Write-Host ""

    if (-not $SkipClipboard) {
        try {
            Set-Clipboard -Value $publicKey
            Write-Host "Public key copied to clipboard."
        }
        catch {
            Write-Warning "Could not copy public key to clipboard: $($_.Exception.Message)"
        }
    }

    Write-Host ""
    Write-Host "Add this public key to GitLab SSH Keys:"
    Write-Host "https://$HostName/-/user_settings/ssh_keys"
    Write-Host ""
    Write-Host "After adding it, test the connection with:"
    Write-Host "ssh -T git@$HostName"
}

$gitFallbacks = @(
    "$env:ProgramFiles\Git\cmd\git.exe",
    "${env:ProgramFiles(x86)}\Git\cmd\git.exe"
)
$sshKeygenFallbacks = @(
    "$env:ProgramFiles\Git\usr\bin\ssh-keygen.exe",
    "${env:ProgramFiles(x86)}\Git\usr\bin\ssh-keygen.exe"
)

$gitPath = Get-ExistingCommandPath -CommandName "git" -FallbackPaths $gitFallbacks
if (-not $gitPath) {
    throw "Git was not found. Install Git for Windows or add git.exe to PATH."
}

$sshKeygenPath = Get-ExistingCommandPath -CommandName "ssh-keygen" -FallbackPaths $sshKeygenFallbacks
if (-not $sshKeygenPath) {
    throw "ssh-keygen was not found. Install Git for Windows or add Git's usr\bin directory to PATH."
}

$GitHost = Normalize-GitHost -HostName $GitHost
if ([string]::IsNullOrWhiteSpace($GitHost)) {
    throw "GitHost cannot be empty."
}

if ($KeyName -ne [IO.Path]::GetFileName($KeyName)) {
    throw "KeyName must be a file name only, not a path."
}

if ([string]::IsNullOrWhiteSpace($Email)) {
    $Email = (& $gitPath config --global user.email 2>$null).Trim()
}

if ([string]::IsNullOrWhiteSpace($Email)) {
    $Email = Read-Host "Enter the email address to store in the SSH key comment"
}

if ([string]::IsNullOrWhiteSpace($Email)) {
    throw "Email cannot be empty."
}

$sshDirectory = Join-Path $HOME ".ssh"
$privateKeyPath = Join-Path $sshDirectory $KeyName
$publicKeyPath = "$privateKeyPath.pub"

if (-not (Test-Path -LiteralPath $sshDirectory -PathType Container)) {
    New-Item -Path $sshDirectory -ItemType Directory -Force | Out-Null
}

if ((Test-Path -LiteralPath $privateKeyPath -PathType Leaf) -and -not $Force) {
    Write-Host "SSH private key already exists: $privateKeyPath"

    if (-not (Test-Path -LiteralPath $publicKeyPath -PathType Leaf)) {
        Write-Host "Public key is missing. Regenerating it from the private key..."
        & $sshKeygenPath -y -f $privateKeyPath | Set-Content -LiteralPath $publicKeyPath -Encoding ascii
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to regenerate public key."
        }
    }

    Show-PublicKey -PublicKeyPath $publicKeyPath -HostName $GitHost -SkipClipboard:$NoClipboard
    return
}

if ((Test-Path -LiteralPath $privateKeyPath -PathType Leaf) -or (Test-Path -LiteralPath $publicKeyPath -PathType Leaf)) {
    if (-not $Force) {
        throw "SSH key files already exist. Use a different -KeyName or pass -Force to replace them."
    }

    Write-Warning "Replacing existing SSH key files for $KeyName."
    Remove-Item -LiteralPath $privateKeyPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $publicKeyPath -Force -ErrorAction SilentlyContinue
}

$passphrase = ""
if ($UsePassphrase) {
    $passphrase = Read-KeyPassphrase
}

Write-Host "Generating Ed25519 SSH key: $privateKeyPath"
& $sshKeygenPath -t ed25519 -C $Email -f $privateKeyPath -N $passphrase
if ($LASTEXITCODE -ne 0) {
    throw "ssh-keygen failed with exit code $LASTEXITCODE."
}

Show-PublicKey -PublicKeyPath $publicKeyPath -HostName $GitHost -SkipClipboard:$NoClipboard
