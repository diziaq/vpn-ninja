<#
.SYNOPSIS
  Writes evidence\SUMMARY-<time>.txt: one line per test with its status, from all evidence files in evidence\.
  Run by every test script at its end and by 3-STOP-MONITOR.cmd; safe to run any time (read-only on the
  evidence files; keeps only the newest SUMMARY file, since each one is rebuilt from all evidence).

  Per test: the newest run that passed (Result PASS or GO), otherwise the newest run.
  v1.0: first version.
#>
[CmdletBinding()]
param([string]$EvidenceDir = '', [switch]$Quiet)

$ScriptVersion = '1.0'
$ErrorActionPreference = 'Continue'
if (-not $EvidenceDir) { $EvidenceDir = Join-Path $PSScriptRoot 'evidence' }
New-Item -ItemType Directory -Path $EvidenceDir -Force | Out-Null

$tests = @(
  @{ key = 'smoke';           file = 'EVIDENCE-smoke-*.txt';           label = '0 smoke test (Xray + sing-box, firefox)' },
  @{ key = 'tunnel-xray';     file = 'EVIDENCE-phase2b-tunnel-*.txt';  label = '1 tunnel test, Xray' },
  @{ key = 'tunnel-sing-box'; file = 'EVIDENCE-phase2b-tunnel-*.txt';  label = '2 router-engine test, sing-box Vision' },
  @{ key = 'monitor';         file = 'EVIDENCE-phase2c-monitor-*.txt'; label = '3 monitor' }
)
$now = Get-Date
$out = New-Object System.Collections.Generic.List[string]
$out.Add('==== RU-PROBE SUMMARY ====')
$out.Add("Script:     write-summary.ps1 v$ScriptVersion")
$out.Add(("Written:    {0} local / {1} UTC" -f $now.ToString('s'), $now.ToUniversalTime().ToString('s')))
$machine = ''
$final = @{}
$out.Add('')
foreach ($t in $tests) {
  $files = @(Get-ChildItem -Path $EvidenceDir -Filter $t.file -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
  $runs = @()
  foreach ($f in $files) {
    $txt = @(Get-Content $f.FullName -ErrorAction SilentlyContinue)
    if (-not $machine) { $m = $txt | Where-Object { $_ -match '^Machine:\s+(\S+)' } | Select-Object -First 1; if ($m) { $machine = ($m -replace '^Machine:\s+(\S+).*$', '$1') } }
    $res = $txt | Where-Object { $_ -match ('^Result ' + [regex]::Escape($t.key) + ': ') } | Select-Object -Last 1
    if (-not $res) {
      # no Result line yet (a monitor still running, or a file from before v1.1): fall back to Status
      $st = $txt | Where-Object { $_ -match '^Status:' } | Select-Object -First 1
      $res = 'INCOMPLETE (' + $(if ($st) { ($st -replace '^Status:\s*', '') } else { 'no status line' }) + ')'
    } else { $res = $res -replace ('^Result ' + [regex]::Escape($t.key) + ': '), '' }
    $runs += [pscustomobject]@{ name = $f.Name; res = $res }
  }
  if ($runs.Count -eq 0) { $pick = [pscustomobject]@{ name = '-'; res = 'NOT RUN' } }
  else {
    $pick = $runs | Where-Object { $_.res -match '^(PASS|GO)\b' } | Select-Object -First 1
    if (-not $pick) { $pick = $runs[0] }
  }
  $final[$t.key] = ($pick.res -split ' ')[0]
  $out.Add(("{0,-42} {1}" -f $t.label, $pick.res))
  $out.Add(("{0,-42} from {1} ({2} run(s))" -f '', $pick.name, $runs.Count))
}
$out.Add('')
$need = @('tunnel-xray', 'tunnel-sing-box', 'monitor')
$passN = @($need | Where-Object { $final[$_] -eq 'PASS' }).Count
$overall = $(if ($passN -eq $need.Count) { 'PASS' } elseif (@($need | Where-Object { $final[$_] -eq 'FAIL' }).Count -gt 0) { 'FAIL' } elseif ($passN -gt 0) { 'PARTIAL' } else { 'INCOMPLETE' })
$out.Add("Overall:    $overall ($passN of 3 required tests PASS)")
$out.Add("Machine:    $(if ($machine) { $machine } else { 'n/a' }) (hash of computer name)")
$out.Add('')
$out.Add('Pass criteria:')
$out.Add('  tunnel test (Xray):   at least one Vision variant PASS (exit IP = server, blocked-site series, 20 MB, >= 80% of group A sites).')
$out.Add('  sing-box test:        at least one sing-box Vision variant PASS (same checks), any fingerprint.')
$out.Add('  monitor:              >= 3 h including >= 1 h of 19:00-23:00 local, >= 97% OK cycles per link, no outage >= 1 h.')
$out.Add('  smoke test:           informational (GO / PARTIAL / STOP), not required.')
$out.Add('')
$out.Add('Every evidence file:')
foreach ($f in @(Get-ChildItem -Path $EvidenceDir -Filter 'EVIDENCE-*.txt' -ErrorAction SilentlyContinue | Sort-Object Name)) {
  $st = Get-Content $f.FullName -ErrorAction SilentlyContinue | Where-Object { $_ -match '^Status:' } | Select-Object -First 1
  $out.Add(("  {0}  {1}" -f $f.Name, $(if ($st) { ($st -replace '^Status:\s*', '') } else { '(no status line)' })))
}
$out.Add('==== END ====')

$file = Join-Path $EvidenceDir ("SUMMARY-{0}.txt" -f $now.ToString('yyyyMMdd-HHmmss'))
$out | Out-File $file -Encoding UTF8
Get-ChildItem -Path $EvidenceDir -Filter 'SUMMARY-*.txt' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $file } | Remove-Item -Force -ErrorAction SilentlyContinue
if (-not $Quiet) { $out | ForEach-Object { Write-Host $_ } }
Write-Host "Summary: $file"
