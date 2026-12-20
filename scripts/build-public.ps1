# Build MailTrack on GitHub Actions and download the IPA.
#
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-public.ps1 [-Owner soryrdh]
#
# The repository is public, so GitHub Actions macOS minutes are free. Pushing to
# main starts ios.yml; this script waits for the newest run, downloads the IPA
# artifact and prints its size and md5. It does not publish a release or touch
# the Drive.

param(
    [string]$Owner = 'soryrdh',
    [string]$TokenFile = 'github-soryrdh.txt',
    [int]$TimeoutMinutes = 45
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$tok = (Get-Content (Join-Path $root ".secrets\$TokenFile") -Raw).Trim()
$hdr = @{ Authorization = "Bearer $tok"; Accept = 'application/vnd.github+json' }
$repo = "$Owner/MailTrack"
$api = "https://api.github.com/repos/$repo"

$runs = Invoke-RestMethod -Uri "$api/actions/runs?per_page=1" -Headers $hdr
$run = $runs.workflow_runs[0]
"run #$($run.run_number) id=$($run.id) $($run.status) / $($run.conclusion)"

$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
while ((Get-Date) -lt $deadline) {
    if ($run.status -eq 'completed') { break }
    Start-Sleep -Seconds 20
    $run = Invoke-RestMethod -Uri "$api/actions/runs/$($run.id)" -Headers $hdr
    "  [$((Get-Date).ToString('HH:mm:ss'))] $($run.status) / $($run.conclusion)"
}
if ($run.conclusion -ne 'success') {
    try {
        $jobs = Invoke-RestMethod -Uri "$api/actions/runs/$($run.id)/jobs?per_page=10" -Headers $hdr
        foreach ($j in $jobs.jobs) {
            "  job $($j.name): $($j.conclusion), $($j.steps.Count) step(s)"
            foreach ($s in $j.steps) { "    step $($s.number) $($s.name): $($s.conclusion)" }
        }
    } catch {}
    throw "run finished as '$($run.conclusion)'"
}

$arts = Invoke-RestMethod -Uri "$api/actions/runs/$($run.id)/artifacts" -Headers $hdr
$art = $arts.artifacts | Where-Object { $_.name -match 'ipa' } | Select-Object -First 1
if (-not $art) { throw 'the run produced no IPA artifact' }

$dir = Join-Path $root "mailtrack\artifacts\build-$($run.run_number)"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$zip = Join-Path $dir 'artifact.zip'
Invoke-WebRequest -Uri "$api/actions/artifacts/$($art.id)/zip" -Headers $hdr -OutFile $zip
Expand-Archive -Path $zip -DestinationPath $dir -Force
$ipa = Get-ChildItem $dir -Filter *.ipa -File | Select-Object -First 1
if (-not $ipa) { throw 'the artifact contained no .ipa' }
$h = (Get-FileHash $ipa.FullName -Algorithm MD5).Hash.ToLower()
"IPA: $($ipa.FullName)"
"size: $($ipa.Length) bytes"
"md5:  $h"
