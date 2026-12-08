<#
.SYNOPSIS
  Test 0 (smoke test): is the full test worth running? Under 2 minutes in every case.

.DESCRIPTION
  For every vless:// link in links.txt:
    - TCP connect to the server port (1 try, 5 s)
    - one tunnel with Xray, fingerprint firefox (the one the router uses): exit address + a 1 MB download, 20 s cap
    - for a Vision link also one tunnel with sing-box (same checks, same cap)
  Every step has a hard time limit, so a server that takes connections and never answers cannot hang it, and
  the whole run stops starting new steps after 100 s. The last line is exactly one of:
    SMOKE: GO - at least one link carries traffic; run the full test (step 1).
    SMOKE: PARTIAL - <which link/client failed>; run the full test, it tells why.
    SMOKE: STOP - no link carries traffic; send the evidence file now, do not run the full test.

  EVIDENCE: evidence\EVIDENCE-smoke-<timestamp>.txt (secrets masked; written also on failure or Ctrl+C).
  Afterwards evidence\SUMMARY-<time>.txt is rewritten (write-summary.ps1).

  v1.0: first version.
#>
[CmdletBinding()]
param(
  [string]$LinksFile = '',
  [string]$XrayPath = '',
  [string]$SingBoxPath = '',
  [string]$Fingerprint = 'firefox',
  [int]$TunnelCapSec = 20,
  [int]$BudgetSec = 100,
  [string]$ExitIpUrl = 'https://api.ipify.org',
  [string]$DownloadUrl = 'https://speed.cloudflare.com/__down?bytes=1000000'
)

$ScriptVersion = '1.0'
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
if (-not $PSScriptRoot) { Write-Host 'Run this as a file (-File .\phase0-smoke.ps1), not by pasting it.'; exit 1 }
$onWindows = ($env:OS -eq 'Windows_NT')
$UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'
. (Join-Path $PSScriptRoot 'probe-lib.ps1')
if (-not $LinksFile)   { $LinksFile   = Join-Path $PSScriptRoot 'links.txt' }
if (-not $XrayPath)    { $XrayPath    = Join-Path $PSScriptRoot $(if ($onWindows) { 'bin\xray.exe' } else { 'bin/xray' }) }
if (-not $SingBoxPath) { $SingBoxPath = Join-Path $PSScriptRoot $(if ($onWindows) { 'bin\sing-box.exe' } else { 'bin/sing-box' }) }
$Error.Clear()

$started = Get-Date
$deadline = $started.AddSeconds($BudgetSec)
$stamp   = $started.ToString('yyyyMMdd-HHmmss')
$RunDir  = Join-Path $PSScriptRoot "runs\smoke-$stamp"
$EvDir   = Join-Path $PSScriptRoot 'evidence'
$EvFile  = Join-Path $EvDir "EVIDENCE-smoke-$stamp.txt"
New-Item -ItemType Directory -Path $RunDir -Force | Out-Null
New-Item -ItemType Directory -Path $EvDir -Force | Out-Null
$MachineId = Get-ShortHash ($env:COMPUTERNAME + '|' + $env:USERDOMAIN)
$RunId     = "smoke-$stamp-$MachineId"
$lines = New-Object System.Collections.Generic.List[string]
function Say([string]$line) { $lines.Add($line); Write-Host $line }
function Left { return ($deadline - (Get-Date)).TotalSeconds }

Say ''
Say "Smoke test v$ScriptVersion (under 2 minutes). Run ID: $RunId"
Say ''

$results = New-Object System.Collections.Generic.List[object]   # link, client, ok, detail
$client = $null
$links = @()
$xrayVersion = 'n/a'; $sbVersion = 'n/a'
$runState = 'INTERRUPTED'

function Test-Tunnel([string]$Kind, [string]$Exe, $L, [int]$Port, [string]$Tag) {
  # Exit address + 1 MB, everything inside $TunnelCapSec (client start included). Returns @(ok, detail).
  $cap = [math]::Min($TunnelCapSec, [int](Left))
  if ($cap -lt 5) { return @($false, 'skipped: time limit of the smoke test reached') }
  $t0 = Get-Date
  $script:client = Start-Client $Kind $Exe $L $Fingerprint $Port $RunDir $Tag ([math]::Min(10, $cap - 2))
  try {
    if (-not $script:client.up) {
      $tail = @(Get-ClientTail $script:client $L 2) -join ' | '
      return @($false, ("local {0} did not start{1}" -f $Kind, $(if ($tail) { ': ' + $tail } else { '' })))
    }
    $rest = [int]($cap - ((Get-Date) - $t0).TotalSeconds)
    if ($rest -lt 2) { return @($false, 'no time left after the client start') }
    $ipCap = [math]::Max(1, [math]::Min(8, $rest - 1))
    $ip = Get-ViaProxyText $Port $ExitIpUrl $ipCap
    if (-not $ip) { return @($false, ("no answer through the tunnel within {0} s (exit address)" -f $ipCap)) }
    $ipNote = $(if ($ip -eq $L.host) { 'exit = server' } else { 'exit is NOT the server' })
    $rest = [int]($cap - ((Get-Date) - $t0).TotalSeconds)
    if ($rest -lt 1) { return @($false, "$ipNote; no time left for the 1 MB download") }
    $d = Invoke-ViaProxy $Port $DownloadUrl $rest
    $ok = ($d.exit -eq 0 -and $d.bytes -ge 1000000)
    return @($ok, ("{0}; 1 MB: {1} ({2} bytes, {3} Mbit/s, curl exit {4})" -f $ipNote, $(if ($ok) { 'OK' } else { 'FAILED' }), $d.bytes, $d.mbps, $d.exit))
  } finally { Stop-Client $script:client; $script:client = $null }
}

try {
  if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { throw 'curl.exe is missing.' }
  if (-not (Test-Path $XrayPath)) { throw 'bin\xray.exe is missing (antivirus?).' }
  $xrayVersion = Get-ExeVersion $XrayPath 15
  if (-not $xrayVersion) { throw 'xray.exe does not start (policy or antivirus?).' }
  if (Test-Path $SingBoxPath) { $sbVersion = Get-ExeVersion $SingBoxPath 20; if (-not $sbVersion) { $sbVersion = 'does not start' } } else { $sbVersion = 'missing' }
  Say "Clients: $xrayVersion; sing-box: $sbVersion"
  if (-not (Test-Path $LinksFile)) { throw "links.txt not found at $LinksFile" }
  $links = Read-Links $LinksFile
  if ($links.Count -eq 0) { throw 'No vless:// links in links.txt. Paste the lines from the password manager, save, start again.' }

  $i = 0
  foreach ($L in $links) {
    $i++
    Say ''
    Say ("== {0}: port {1} type={2} id={3}" -f $L.name, $L.port, $L.type, (Mask $L.id))
    $tcp = $false
    if ((Left) -ge 5) { $tcp = Test-Tcp $L.host $L.port 5000 }
    Say ("   TCP connect: {0}" -f $(if ($tcp) { 'OK' } else { 'FAILED (no connection within 5 s)' }))
    $kinds = @('xray'); if (Test-IsVision $L) { $kinds += 'sing-box' }
    foreach ($k in $kinds) {
      if (-not $tcp) { $r = @($false, 'not tried: TCP connect failed') }
      elseif ($k -eq 'sing-box' -and $sbVersion -notmatch 'version') { $r = @($false, "not tried: sing-box $sbVersion") }
      else { $r = Test-Tunnel $k $(if ($k -eq 'xray') { $XrayPath } else { $SingBoxPath }) $L (Get-FreePort (10950 + 2 * $i + $(if ($k -eq 'xray') { 0 } else { 1 }))) ("{0}{1}" -f $k.Substring(0, 1), $i) }
      $results.Add([pscustomobject]@{ link = $L.name; client = $k; ok = [bool]$r[0]; detail = $r[1] })
      Say ("   {0,-8} fp={1}: {2}  {3}" -f $k, $Fingerprint, $(if ($r[0]) { 'PASS' } else { 'FAIL' }), $r[1])
    }
  }
  $runState = 'COMPLETED'
} catch {
  $runState = 'ABORTED'
  Say ('ERROR: ' + $_.Exception.Message)
} finally {
  Stop-Client $client
  Get-ChildItem $RunDir -Filter 'client-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
  $okN = @($results | Where-Object { $_.ok }).Count
  $failed = @($results | Where-Object { -not $_.ok } | ForEach-Object { "$($_.link)/$($_.client)" })
  if ($okN -ge 1 -and $failed.Count -eq 0) { $smoke = 'GO'; $verdictLine = 'SMOKE: GO - at least one link carries traffic; run the full test (step 1).'; $status = 'PASS' }
  elseif ($okN -ge 1) { $smoke = 'PARTIAL'; $verdictLine = ('SMOKE: PARTIAL - {0} failed; run the full test, it tells why.' -f ($failed -join ', ')); $status = 'PARTIAL' }
  else { $smoke = 'STOP'; $verdictLine = 'SMOKE: STOP - no link carries traffic; send the evidence file now, do not run the full test.'; $status = 'FAIL' }
  if ($runState -eq 'INTERRUPTED') { $status = 'INCOMPLETE (interrupted: Ctrl+C or window closed)' }
  $finished = Get-Date
  Say ''
  Say ("Result smoke: {0} ({1} of {2} tunnels carried traffic; {3:N0} s)" -f $smoke, $okN, $results.Count, ($finished - $started).TotalSeconds)

  $ev = New-Object System.Collections.Generic.List[string]
  $ev.Add('==== RU-PROBE EVIDENCE ====')
  $ev.Add("Script:     phase0-smoke.ps1 v$ScriptVersion")
  $ev.Add("Run ID:     $RunId")
  $ev.Add("Machine:    $MachineId (hash of computer name)")
  $ev.Add(("Started:    {0} local / {1} UTC" -f $started.ToString('s'), $started.ToUniversalTime().ToString('s')))
  $ev.Add(("Finished:   {0} local / {1} UTC ({2:N0} s)" -f $finished.ToString('s'), $finished.ToUniversalTime().ToString('s'), ($finished - $started).TotalSeconds))
  $ev.Add("Status:     $status")
  $ev.Add("Parameters: Fingerprint=$Fingerprint; TunnelCapSec=$TunnelCapSec; BudgetSec=$BudgetSec; links=$(@($links).Count); xray=$xrayVersion; sing-box=$sbVersion")
  $ev.Add('')
  $ev.Add('---- Results ----')
  foreach ($l in $lines) { $ev.Add($l) }
  $ev.Add($verdictLine)
  $ev.Add('')
  $ev.Add('---- Errors during run (includes ones the script handled; for diagnosis) ----')
  $errGroups = @($Error | Group-Object { (($_.Exception.Message -replace '\s+', ' ').Trim()) } | Sort-Object Count -Descending | Select-Object -First 10)
  if ($errGroups.Count -eq 0) { $ev.Add('(none)') } else { foreach ($g in $errGroups) { $ev.Add(('- [{0}x] {1}' -f $g.Count, $g.Name)) } }
  $ev.Add('==== END ====')
  $ev | Out-File $EvFile -Encoding UTF8
  Write-Summary-Safe $PSScriptRoot
  Write-Host ''
  Write-Host "Evidence: $EvFile"
  Write-Host $verdictLine
}
