<#
.SYNOPSIS
    Bulk clean/delete all runs for a specified GitHub Action Workflow in a Repo.
    Supports both command-line parameters and interactive workflow selection.

.PARAMETER Repo
    Format: owner/repo

.PARAMETER Token
    GitHub Token with repo permissions

.PARAMETER Workflow
    Workflow file name or workflow ID

.EXAMPLE
    .\Clean-GitHubActionsRuns.ps1 -Repo "myname/myrepo" -Token "ghp_xxxxx" -Workflow "8934856"
#>

param(
    [string]$Repo,
    [string]$Token,
    [string]$Workflow
)

function Read-Safe([string]$prompt){
    Write-Host -NoNewline $prompt -ForegroundColor Cyan
    Read-Host
}

# -------- Parameter Checks & Interaction --------
if(-not $Repo){
    $Repo = Read-Safe "Enter repository (format owner/repo): "
}
if(-not $Token){
    $Token = Read-Safe "Enter GitHub Token: "
}
$headers = @{
    Authorization = "token $Token"
    Accept        = "application/vnd.github+json"
}

# -------- Workflow Selection --------
if(-not $Workflow){
    # Get workflows list
    Write-Host "`nFetching workflow list..." -ForegroundColor Cyan
    try {
        $wurl = "https://api.github.com/repos/$Repo/actions/workflows"
        $wresp = Invoke-RestMethod -Uri $wurl -Headers $headers -Method Get
    } catch {
        Write-Host "Failed to fetch workflow list. Please check Repo/Token." -ForegroundColor Red
        Write-Host "Error details:" -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Yellow
        if ($_.ErrorDetails) {
            Write-Host $_.ErrorDetails.Message -ForegroundColor Yellow
        }
        exit 1
    }

    if ($wresp.workflows.Count -eq 0) {
        Write-Host "No workflows found in this repository." -ForegroundColor Red
        exit 1
    }

    # Show selectable workflows
    Write-Host "`nAvailable workflows:" -ForegroundColor White
    $i = 1
    $wfArr = @()
    foreach($w in $wresp.workflows){
        Write-Host ("[$i] id: $($w.id)`t name: $($w.name) `t(path: $($w.path))") -ForegroundColor Yellow
        $wfArr += $w
        $i++
    }
    do {
        $picked = Read-Safe "Select a workflow by number (or enter workflow id): "
        if($picked -as [int]){
            $index = [int]$picked
            if($index -ge 1 -and $index -le $wfArr.Count){
                $Workflow = "$($wfArr[$index-1].id)"
                break
            }
        }
        if($picked -match "^\d+$") {
            $Workflow = $picked
            break
        }
        Write-Host "Invalid input, please try again!" -ForegroundColor Red
    } while ($true)
}

Write-Host "`nPreparation done, starting to clean runs..." -ForegroundColor Magenta

# --------- Main RUNS Cleanup Loop ---------
$page = 1
$per_page = 100
$totalDeleted = 0

do {
    $runsUrl = "https://api.github.com/repos/$Repo/actions/workflows/$Workflow/runs?per_page=$per_page&page=$page"
    try {
        $response = Invoke-RestMethod -Uri $runsUrl -Headers $headers -Method Get
    } catch {
        Write-Host "Failed to fetch runs!" -ForegroundColor Red
        Write-Host "Error details:" -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Yellow
        if ($_.ErrorDetails) {
            Write-Host $_.ErrorDetails.Message -ForegroundColor Yellow
        }
        break
    }

    if (!$response.workflow_runs -or $response.workflow_runs.Count -eq 0) {
        if ($totalDeleted -eq 0) {
            Write-Host "No runs to delete." -ForegroundColor Yellow
        }
        break
    }

    foreach ($run in $response.workflow_runs) {
        $runId = $run.id
        $delUrl = "https://api.github.com/repos/$Repo/actions/runs/$runId"
        try {
            Invoke-RestMethod -Uri $delUrl -Headers $headers -Method Delete -ErrorAction Stop
            Write-Host "Deleted Run $runId" -ForegroundColor Green
            $totalDeleted++
        } catch {
            Write-Host "Failed to delete Run $runId" -ForegroundColor Red
            Write-Host $_.Exception.Message -ForegroundColor Yellow
            if ($_.ErrorDetails) {
                Write-Host $_.ErrorDetails.Message -ForegroundColor Yellow
            }
        }
    }
    $page++
} while ($true)

Write-Host "`nDone! Total $totalDeleted runs cleaned." -ForegroundColor Magenta