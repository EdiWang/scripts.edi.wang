param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[^@<>\s\x00-\x1F]+@[a-zA-Z0-9.-]+\z')]
    [string[]]$Addresses
)

function Read-SmtpResponse {
    do {
        $line = $reader.ReadLine()
        if ($null -eq $line) { throw 'SMTP connection closed' }
        $line
    } while ($line -match '^\d{3}-')
}

function Write-SmtpStatus {
    param([string]$Stage, [string[]]$Response)

    $status, $color = switch -Regex ($Response[-1]) {
        '^2\d{2}(?: |$)' { 'ACCEPTED', 'Green'; break }
        '^4\d{2}(?: |$)' { 'TEMPORARY FAILURE', 'Yellow'; break }
        '^5\d{2}(?: |$)' { 'REJECTED', 'Red'; break }
        default { 'UNEXPECTED REPLY', 'Magenta' }
    }

    Write-Host "  [$status] $Stage" -ForegroundColor $color
    Write-Output $Response
}

Write-Host "SMTP email check | $($Addresses.Count) addresses" -ForegroundColor Cyan

foreach ($address in $Addresses) {
    Write-Host ''
    Write-Output "Address: $address"
    $client = [System.Net.Sockets.TcpClient]::new()

    try {
        $stage = 'DNS'
        $domain = ($address -split '@')[-1]
        $mx = Resolve-DnsName -Name $domain -Type MX -ErrorAction Stop |
            Where-Object Type -eq 'MX' |
            Sort-Object Preference |
            Select-Object -First 1 -ExpandProperty NameExchange

        if ([string]::IsNullOrWhiteSpace($mx) -or $mx -eq '.') {
            throw "No usable MX record for $domain"
        }

        Write-Host "  MX: ${mx}:25" -ForegroundColor Cyan
        $stage = 'CONNECT'
        $connection = $client.ConnectAsync($mx, 25)
        if (-not $connection.Wait(7000)) {
            throw 'SMTP connection timed out'
        }

        $stream = $client.GetStream()
        $stream.ReadTimeout = 7000
        $stream.WriteTimeout = 7000

        $reader = [System.IO.StreamReader]::new($stream)
        $writer = [System.IO.StreamWriter]::new($stream)
        $writer.NewLine = "`r`n"
        $writer.AutoFlush = $true

        $stage = 'GREETING'
        $null = @(Read-SmtpResponse)

        $stage = 'EHLO'
        $writer.WriteLine('EHLO localhost')
        $null = @(Read-SmtpResponse)

        $stage = 'MAIL FROM'
        $writer.WriteLine('MAIL FROM:<>')
        $senderResponse = @(Read-SmtpResponse)

        if ($senderResponse[-1] -match '^250') {
            $stage = 'RCPT TO'
            $writer.WriteLine("RCPT TO:<$address>")
            Write-SmtpStatus -Stage $stage -Response @(Read-SmtpResponse)
        } else {
            Write-SmtpStatus -Stage $stage -Response $senderResponse
        }

        $stage = 'QUIT'
        $writer.WriteLine('QUIT')
        $null = @(Read-SmtpResponse)
    } catch {
        Write-Host "  [ERROR] $stage" -ForegroundColor Red
        Write-Output $_.Exception.Message
    } finally {
        $client.Dispose()
    }
}