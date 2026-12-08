<#
.SYNOPSIS
  Phase 2b: do the VPN protocols on our server get through this Russian line?
  No admin rights, no drivers: uses the portable Xray and sing-box clients as local proxies. 20-30 minutes.

.DESCRIPTION
  Reads the VPN links (vless://...) from links.txt. For each link it tries several browser
  fingerprints. For every variant it starts a client as a local proxy on 127.0.0.1 and checks:
    - exit IP     traffic really leaves through the server
    - series      repeated requests to a site blocked in Russia (catches delayed blocking)
    - download    20 MB through the tunnel (catches the ~16 KB freeze, measures speed)
    - services    the services.txt list through the tunnel
  Part A: Xray (bin\xray.exe), every link, fingerprints chrome/firefox/safari (XHTTP: chrome/firefox).
  Part B: sing-box (bin\sing-box.exe, upstream 1.14.7: close to, not identical with, the router's
          podkop-engine 1.14.6), Vision links only, fingerprints chrome/firefox/safari. XHTTP is not tested
          with sing-box (the router uses Vision only).

  EVIDENCE (send this file back):
    evidence\EVIDENCE-phase2b-tunnel-<timestamp>.txt
  Secrets (client ID, keys) are masked in it. Written even on failure or Ctrl+C.
  Afterwards evidence\SUMMARY-<time>.txt is rewritten (write-summary.ps1).

  v1.1: part B (sing-box); Status line PASS|PARTIAL|FAIL|INCOMPLETE and "Result tunnel-xray/tunnel-sing-box"
        lines for the summary; shared functions in probe-lib.ps1; no download of Xray any more (bundled);
        client configs deleted as soon as the client listens. Xray part unchanged in behaviour.

  Run from a normal (non-admin) PowerShell window:
    powershell -NoProfile -ExecutionPolicy Bypass -File .\phase2b-tunnel.ps1
#>
[CmdletBinding()]
param(
  [string]$LinksFile = '',
  [string]$ServicesFile = '',
  [string]$XrayPath = '',
  [string]$SingBoxPath = '',
  [int]$SeriesCount = 6,
  [int]$SeriesGap = 10,
  [string]$Clients = 'xray,sing-box',
  [string]$ExitIpUrl = 'https://api.ipify.org',
  [string]$DownloadUrl = 'https://speed.cloudflare.com/__down?bytes=20000000'
)

$ScriptVersion = '1.1'
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
if (-not $PSScriptRoot) { Write-Host 'Run this as a file (-File .\phase2b-tunnel.ps1), not by pasting it.'; exit 1 }
$onWindows = ($env:OS -eq 'Windows_NT')
$UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'
. (Join-Path $PSScriptRoot 'probe-lib.ps1')
if (-not $LinksFile)    { $LinksFile    = Join-Path $PSScriptRoot 'links.txt' }
if (-not $ServicesFile) { $ServicesFile = Join-Path $PSScriptRoot 'services.txt' }
if (-not $XrayPath)    { $XrayPath    = Join-Path $PSScriptRoot $(if ($onWindows) { 'bin\xray.exe' } else { 'bin/xray' }) }
if (-not $SingBoxPath) { $SingBoxPath = Join-Path $PSScriptRoot $(if ($onWindows) { 'bin\sing-box.exe' } else { 'bin/sing-box' }) }
$useClients = @($Clients -split '[,\s]+' | Where-Object { $_ })
$Error.Clear()

$started = Get-Date
$stamp   = $started.ToString('yyyyMMdd-HHmmss')
$RunDir  = Join-Path $PSScriptRoot "runs\phase2b-tunnel-$stamp"
$EvDir   = Join-Path $PSScriptRoot 'evidence'
$EvFile  = Join-Path $EvDir "EVIDENCE-phase2b-tunnel-$stamp.txt"
New-Item -ItemType Directory -Path $RunDir -Force | Out-Null
New-Item -ItemType Directory -Path $EvDir -Force | Out-Null

$MachineId = Get-ShortHash ($env:COMPUTERNAME + '|' + $env:USERDOMAIN)
$RunId     = "phase2b-tunnel-$stamp-$MachineId"
$summary = New-Object System.Collections.Generic.List[string]
$console = New-Object System.Collections.Generic.List[string]
$rows    = New-Object System.Collections.Generic.List[object]
function Log([string]$line) { $console.Add($line); Write-Host $line }
function Say([string]$line) { $summary.Add($line); Log $line }

Log ''
Log "Phase 2b tunnel test v$ScriptVersion. Run ID: $RunId"
Log 'Takes 20-30 minutes. Leave the window open.'
Log "Evidence file will be: $EvFile"
Log ''

$runState = 'INTERRUPTED'   # COMPLETED | ABORTED | INTERRUPTED
$client = $null
$links = @()
$xrayVersion = 'n/a'
$sbVersion = 'n/a'
$resXray = 'INCOMPLETE (not run)'
$resSb   = 'INCOMPLETE (not run)'
$status  = 'INCOMPLETE'

function Test-Variant([string]$Kind, [string]$Exe, $L, [string]$Fp, [int]$Port, [string]$Tag, [string]$VName, $Services) {
  # One client + fingerprint: exit IP, series, 20 MB, services. Adds rows, returns the verdict.
  $script:client = Start-Client $Kind $Exe $L $Fp $Port $RunDir $Tag 10
  try {
    if (-not $script:client.up) {
      Say 'Local proxy did not start (see the client log).'
      foreach ($t in (Get-ClientTail $script:client $L)) { Say ('   ' + $Kind + ': ' + $t) }
      $rows.Add([pscustomobject]@{ variant = $VName; test = 'start'; result = 'FAIL'; detail = "$Kind did not listen" })
      $rows.Add([pscustomobject]@{ variant = $VName; test = 'VERDICT'; result = 'FAIL'; detail = '' })
      return 'FAIL'
    }
    # exit IP
    $exitIp = Get-ViaProxyText $Port $ExitIpUrl
    $ipOk = ($exitIp -eq $L.host)
    $rows.Add([pscustomobject]@{ variant = $VName; test = 'exit-ip'; result = $(if ($ipOk) { 'OK' } elseif ($exitIp) { 'OTHER' } else { 'FAIL' }); detail = $(if ($exitIp) { $exitIp } else { 'no answer' }) })
    Say ("Exit IP through tunnel: {0} ({1})" -f $(if ($exitIp) { $exitIp } else { 'no answer' }), $(if ($ipOk) { 'matches server' } else { 'PROBLEM' }))

    # series
    $okS = 0; $marks = @()
    for ($n = 1; $n -le $SeriesCount; $n++) {
      $r = Invoke-ViaProxy $Port 'https://www.instagram.com/' 20
      $good = ($r.exit -eq 0 -and $r.http -match '^[23]')
      if ($good) { $okS++ }
      $marks += $(if ($good) { $r.http } else { "x$($r.exit)" })
      if ($n -lt $SeriesCount) { Start-Sleep -Seconds $SeriesGap }
    }
    $rows.Add([pscustomobject]@{ variant = $VName; test = 'series'; result = "$okS/$SeriesCount"; detail = ($marks -join ' ') })
    Say ("Series to instagram.com: {0}/{1} OK  [{2}]" -f $okS, $SeriesCount, ($marks -join ' '))

    # download
    $d = Invoke-ViaProxy $Port $DownloadUrl 45
    $dClass = if ($d.exit -eq 0 -and $d.bytes -ge 19000000) { 'OK' } elseif ($d.bytes -ge 1000000) { 'SLOW' } elseif ($d.bytes -gt 0) { 'FREEZE' } else { 'FAIL' }
    $rows.Add([pscustomobject]@{ variant = $VName; test = 'download-20MB'; result = $dClass; detail = ("{0} bytes, {1} Mbit/s, exit {2}" -f $d.bytes, $d.mbps, $d.exit) })
    Say ("Download 20 MB: {0} ({1} bytes, {2} Mbit/s)" -f $dClass, $d.bytes, $d.mbps)

    # services
    $grp = @{}
    foreach ($s in $Services) {
      $r = Invoke-ViaProxy $Port $s.url 12
      $good = ($r.exit -eq 0 -and $r.http -match '^[23]')
      if (-not $grp.ContainsKey($s.group)) { $grp[$s.group] = @(0, 0) }
      $grp[$s.group][1]++; if ($good) { $grp[$s.group][0]++ }
      $rows.Add([pscustomobject]@{ variant = $VName; test = "svc-$($s.group)"; result = $(if ($good) { 'OK' } else { 'FAIL' }); detail = ("{0} {1}" -f $(if ($r.exit -eq 0) { "HTTP_$($r.http)" } else { "exit $($r.exit)" }), $s.url) })
    }
    $svcLine = (@('X', 'A', 'C', 'B') | Where-Object { $grp.ContainsKey($_) } | ForEach-Object { "$_ $($grp[$_][0])/$($grp[$_][1])" }) -join ', '
    Say ("Services through tunnel: {0}" -f $svcLine)

    $aOk = if ($grp.ContainsKey('A') -and $grp['A'][1] -gt 0) { $grp['A'][0] / $grp['A'][1] } else { 0 }
    $pass = $ipOk -and ($okS -ge ($SeriesCount - 1)) -and ($dClass -eq 'OK') -and ($aOk -ge 0.8)
    $verdict = if ($pass) { 'PASS' } elseif ($ipOk -and $okS -gt 0) { 'PARTIAL' } else { 'FAIL' }
    $rows.Add([pscustomobject]@{ variant = $VName; test = 'VERDICT'; result = $verdict; detail = '' })
    Say ("Variant verdict: {0}" -f $verdict)
    if ($verdict -ne 'PASS') { foreach ($t in (Get-ClientTail $script:client $L)) { Say ('   ' + $Kind + ': ' + $t) } }
    return $verdict
  } finally { Stop-Client $script:client; $script:client = $null }
}

try {
  if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { throw 'curl.exe is missing.' }

  # ---------- 1. Clients ----------
  Say '== 1. Portable clients =='
  if ($useClients -contains 'xray') {
    if (-not (Test-Path $XrayPath)) { throw 'bin\xray.exe is missing (antivirus?). This itself is a result: send this evidence file.' }
    $xrayVersion = Get-ExeVersion $XrayPath
    if (-not $xrayVersion) { throw 'xray.exe does not start (blocked by policy or antivirus?).' }
    Say "Xray client: $xrayVersion"
  }
  if ($useClients -contains 'sing-box') {
    if (-not (Test-Path $SingBoxPath)) { Say 'sing-box: bin\sing-box.exe is missing (antivirus?); part B cannot run.'; $sbVersion = 'missing' }
    else {
      $sbVersion = Get-ExeVersion $SingBoxPath 60
      if (-not $sbVersion) { Say 'sing-box: sing-box.exe does not start (policy or antivirus?); part B cannot run.'; $sbVersion = 'does not start' }
      else { Say "sing-box client: $sbVersion (upstream; the router runs podkop-engine 1.14.6: close, not identical)" }
    }
  }

  # ---------- 2. Links ----------
  Say ''
  Say '== 2. VPN links =='
  if (-not (Test-Path $LinksFile)) { throw "links.txt not found at $LinksFile" }
  $links = Read-Links $LinksFile
  if ($links.Count -eq 0) { throw 'No vless:// links in links.txt. Paste the lines from the password manager.' }
  foreach ($L in $links) { Say ("{0}: {1}:{2} type={3} flow={4} sni={5} id={6}" -f $L.name, $L.host, $L.port, $L.type, $(if ($L.flow) { $L.flow } else { '-' }), $L.sni, (Mask $L.id)) }

  # ---------- 3. Service list ----------
  $services = @()
  if (Test-Path $ServicesFile) {
    $services = @(Get-Content $ServicesFile | Where-Object { $_ -and ($_.Trim() -notmatch '^#') } | ForEach-Object {
      $p = $_.Trim() -split '\s+', 3
      if ($p.Count -ge 2 -and $p[0] -match '^[XABC]$' -and $p[1] -match '^https?://') { [pscustomobject]@{ group = $p[0].ToUpper(); url = $p[1] } }
    })
  }

  # ---------- 4. Part A: Xray ----------
  $vi = 0
  if ($useClients -contains 'xray') {
    foreach ($L in $links) {
      $fps = if ($L.type -eq 'xhttp') { @('chrome', 'firefox') } else { @('chrome', 'firefox', 'safari') }
      foreach ($fp in $fps) {
        $vi++
        $vname = "$($L.name) fp=$fp"
        Say ''
        Say ("== 3.{0} Variant: {1} ==" -f $vi, $vname)
        try { [void](Test-Variant 'xray' $XrayPath $L $fp (Get-FreePort (10800 + $vi)) "x$vi" $vname $services) }
        catch { Say ("ERROR in variant {0}: {1}" -f $vname, $_.Exception.Message) }
      }
    }
  }

  # ---------- 5. Part B: sing-box, Vision links ----------
  $si = 0
  if ($useClients -contains 'sing-box') {
    Say ''
    Say '== 4. sing-box (router engine family), Vision links only =='
    $vision = @($links | Where-Object { Test-IsVision $_ })
    if ($sbVersion -notmatch 'version') { Say 'Not run: sing-box is not available (see section 1).' }
    elseif ($vision.Count -eq 0) { Say 'Not run: no Vision link in links.txt (XHTTP is not tested with sing-box).' }
    else {
      foreach ($L in $vision) {
        foreach ($fp in @('chrome', 'firefox', 'safari')) {
          $si++
          $vname = "sing-box $($L.name) fp=$fp"
          Say ''
          Say ("== 4.{0} Variant: {1} ==" -f $si, $vname)
          try { [void](Test-Variant 'sing-box' $SingBoxPath $L $fp (Get-FreePort (10850 + $si)) "s$si" $vname $services) }
          catch { Say ("ERROR in variant {0}: {1}" -f $vname, $_.Exception.Message) }
        }
      }
    }
  }
  $runState = 'COMPLETED'
} catch {
  $runState = 'ABORTED'
  Say ('ERROR (run aborted): ' + $_.Exception.Message)
} finally {
  Stop-Client $client

  # ---------- Overall ----------
  $verdicts = @($rows | Where-Object { $_.test -eq 'VERDICT' })
  $vx = @($verdicts | Where-Object { $_.variant -notlike 'sing-box *' })
  $vs = @($verdicts | Where-Object { $_.variant -like 'sing-box *' })
  $visionNames = @($links | Where-Object { Test-IsVision $_ } | ForEach-Object { $_.name })
  $vxVisionPass = @($vx | Where-Object { $_.result -eq 'PASS' -and ($visionNames -contains (($_.variant -split ' fp=')[0])) }).Count
  $vxPass = @($vx | Where-Object { $_.result -eq 'PASS' }).Count
  $vsPass = @($vs | Where-Object { $_.result -eq 'PASS' }).Count
  if ($useClients -contains 'xray') {
    if ($vxVisionPass -ge 1) { $resXray = "PASS ($vxPass of $($vx.Count) Xray variants pass, $vxVisionPass of them Vision)" }
    elseif ($runState -ne 'COMPLETED') { $resXray = "INCOMPLETE ($vxPass of $($vx.Count) Xray variants pass so far; run not finished)" }
    elseif ($vxPass -ge 1) { $resXray = "PARTIAL ($vxPass of $($vx.Count) Xray variants pass, none of them Vision)" }
    else { $resXray = "FAIL (0 of $($vx.Count) Xray variants pass)" }
  } else { $resXray = 'INCOMPLETE (Xray not selected)' }
  if ($useClients -contains 'sing-box') {
    if ($vsPass -ge 1) { $resSb = "PASS ($vsPass of $($vs.Count) sing-box Vision variants pass)" }
    elseif ($runState -ne 'COMPLETED' -or $vs.Count -eq 0) { $resSb = "INCOMPLETE ($vsPass of $($vs.Count) sing-box variants pass; sing-box $sbVersion)" }
    else { $resSb = "FAIL (0 of $($vs.Count) sing-box Vision variants pass)" }
  } else { $resSb = 'INCOMPLETE (sing-box not selected)' }
  $rx = ($resXray -split ' ')[0]; $rs = ($resSb -split ' ')[0]
  if ($runState -ne 'COMPLETED') { $status = "INCOMPLETE ($(if ($runState -eq 'ABORTED') { 'run aborted, see ERROR' } else { 'interrupted: Ctrl+C or window closed' }))" }
  elseif ($rx -eq 'PASS' -and $rs -eq 'PASS') { $status = 'PASS' }
  elseif ($rx -eq 'FAIL' -and $rs -ne 'PASS') { $status = 'FAIL' }
  else { $status = 'PARTIAL' }
  Say ''
  Say '== 5. Overall =='
  foreach ($vv in $verdicts) { Say ("   {0,-48} {1}" -f $vv.variant, $vv.result) }
  Say ("Result tunnel-xray: {0}" -f $resXray)
  Say ("Result tunnel-sing-box: {0}" -f $resSb)
  Say 'Pass criteria: at least one Xray Vision variant PASS; at least one sing-box Vision variant PASS.'
  Say '  Variant PASS = exit IP is the server, instagram series >= 5 of 6, 20 MB complete, >= 80% of group A sites open.'

  try { $rows | Export-Csv -Path (Join-Path $RunDir 'tunnel.csv') -NoTypeInformation -Encoding UTF8 } catch { }
  try { $console | Out-File (Join-Path $RunDir 'console.log') -Encoding UTF8 } catch { }
  # client configs contain secrets: none should be left, remove any anyway
  Get-ChildItem $RunDir -Filter 'client-*.json' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

  $finished = Get-Date
  $ev = New-Object System.Collections.Generic.List[string]
  $ev.Add('==== RU-PROBE EVIDENCE ====')
  $ev.Add("Script:     phase2b-tunnel.ps1 v$ScriptVersion")
  $ev.Add("Run ID:     $RunId")
  $ev.Add("Machine:    $MachineId (hash of computer name)")
  $ev.Add(("Started:    {0} local / {1} UTC" -f $started.ToString('s'), $started.ToUniversalTime().ToString('s')))
  $ev.Add(("Finished:   {0} local / {1} UTC ({2:N1} min)" -f $finished.ToString('s'), $finished.ToUniversalTime().ToString('s'), ($finished - $started).TotalMinutes))
  $ev.Add("Status:     $status")
  $ev.Add("Parameters: SeriesCount=$SeriesCount; SeriesGap=$SeriesGap s; Clients=$($useClients -join ','); links=$(@($links).Count); xray=$xrayVersion; sing-box=$sbVersion")
  $ev.Add('')
  $ev.Add('---- Results ----')
  foreach ($l in $summary) { $ev.Add($l) }
  $ev.Add('')
  $ev.Add('---- Detail ----')
  foreach ($r in $rows) { $ev.Add(('{0,-48} {1,-14} {2,-8} {3}' -f $r.variant, $r.test, $r.result, $r.detail)) }
  $ev.Add('')
  $ev.Add('---- Errors during run (includes ones the script handled; for diagnosis) ----')
  $errGroups = @($Error | Group-Object { (($_.Exception.Message -replace '\s+', ' ').Trim()) } | Sort-Object Count -Descending | Select-Object -First 15)
  if ($errGroups.Count -eq 0) { $ev.Add('(none)') } else { foreach ($g in $errGroups) { $ev.Add(('- [{0}x] {1}' -f $g.Count, $g.Name)) } }
  $ev.Add('')
  $ev.Add('---- Raw files kept on the PC (send only if asked) ----')
  foreach ($f in @('tunnel.csv', 'console.log')) {
    $p = Join-Path $RunDir $f
    if (Test-Path $p) { $ev.Add(("runs\phase2b-tunnel-{0}\{1}  sha256 {2}" -f $stamp, $f, (Get-Sha256 $p))) }
  }
  $ev.Add('==== END ====')
  $ev | Out-File $EvFile -Encoding UTF8
  Write-Summary-Safe $PSScriptRoot
  Write-Host ''
  Write-Host "Status: $status"
  Write-Host "EVIDENCE FILE TO SEND BACK: $EvFile"
}
