# probe-lib.ps1 v1.0 - functions shared by phase0-smoke.ps1 and phase2b-tunnel.ps1 (dot-sourced, never run alone).
# Needs $onWindows and $UA set by the caller. PowerShell 5.1 compatible.

function Get-ShortHash([string]$s) {
  try { $sha = [System.Security.Cryptography.SHA256]::Create(); $b = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($s)); return (($b[0..3] | ForEach-Object { $_.ToString('x2') }) -join '') } catch { return 'unknown' }
}
function Get-Sha256([string]$path) {
  try { return (Get-FileHash -Algorithm SHA256 -Path $path -ErrorAction Stop).Hash.ToLower() } catch { return 'n/a' }
}
function Test-Tcp([string]$HostName, [int]$Port, [int]$TimeoutMs = 1500) {
  $c = $null
  try { $c = New-Object System.Net.Sockets.TcpClient; $iar = $c.BeginConnect($HostName, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) { return $false }; $c.EndConnect($iar); return $true }
  catch { return $false } finally { if ($c) { $c.Close() } }
}
function To-Num([string]$s) {
  $d = 0.0
  if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
  return 0.0
}
function Write-NoBom([string]$path, [string]$text) { [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false))) }
function Mask([string]$s) { if (-not $s) { return '' }; if ($s.Length -le 8) { return '****' }; return ($s.Substring(0, 4) + '...' + $s.Substring($s.Length - 4)) }
function Get-FreePort([int]$from) { $p = $from; while (Test-Tcp '127.0.0.1' $p 200) { $p++ }; return $p }

function Invoke-ViaProxy([int]$Port, [string]$Url, [int]$MaxTime) {
  $cargs = @('-s', '-o', 'NUL', '-m', "$MaxTime", '--connect-timeout', '10', '-A', $UA, '--socks5-hostname', "127.0.0.1:$Port",
             '-w', '%{http_code}|%{size_download}|%{speed_download}|%{time_total}', $Url)
  if (-not $onWindows) { $cargs[2] = '/dev/null' }
  $raw = (& curl.exe @cargs 2>$null) -join ''
  $exit = $LASTEXITCODE
  $f = $raw -split '\|'; while ($f.Count -lt 4) { $f += '' }
  [pscustomobject]@{ exit = $exit; http = $f[0]; bytes = [int64](To-Num $f[1]); mbps = [math]::Round((To-Num $f[2]) * 8 / 1e6, 1); total = $f[3] }
}
function Get-ViaProxyText([int]$Port, [string]$Url, [int]$MaxTime = 15) {
  return ((& curl.exe -s -m $MaxTime --socks5-hostname "127.0.0.1:$Port" $Url 2>$null) -join '').Trim()
}

function Get-ExeVersion([string]$Exe, [int]$TimeoutSec = 20) {
  # First line of "<exe> version", or '' when it does not start or does not answer in time (antivirus scan, policy).
  $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
  try {
    $p = Start-Process -FilePath $Exe -ArgumentList @('version') -PassThru -NoNewWindow -RedirectStandardOutput $o -RedirectStandardError $e
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill() } catch { }; return '' }
    return [string](Get-Content $o -ErrorAction SilentlyContinue | Select-Object -First 1)
  } catch { return '' } finally { Remove-Item $o, $e -Force -ErrorAction SilentlyContinue }
}

function Parse-Vless([string]$line) {
  $u = [System.Uri]$line.Trim()
  $q = @{}
  foreach ($kv in ($u.Query.TrimStart('?') -split '&')) {
    if (-not $kv) { continue }
    $p = $kv -split '=', 2
    $q[$p[0]] = [System.Uri]::UnescapeDataString($(if ($p.Count -gt 1) { $p[1] } else { '' }))
  }
  $nm = [System.Uri]::UnescapeDataString($u.Fragment.TrimStart('#'))
  if (-not $nm) { $nm = "link-$($u.Port)" }
  [pscustomobject]@{
    name = $nm; id = [System.Uri]::UnescapeDataString($u.UserInfo)
    host = $u.Host; port = $u.Port; type = $(if ($q['type']) { $q['type'] } else { 'tcp' }); flow = [string]$q['flow']
    sni = [string]$q['sni']; pbk = [string]$q['pbk']; sid = [string]$q['sid']; path = [string]$q['path']; mode = $(if ($q['mode']) { $q['mode'] } else { 'auto' })
  }
}
function Read-Links([string]$File) {
  return @(Get-Content $File | Where-Object { $_ -match '^\s*vless://' } | ForEach-Object { Parse-Vless $_ })
}
function Test-IsVision($L) { return ($L.type -ne 'xhttp') }

function New-ClientConfig($L, [string]$Fp, [int]$Port) {
  # Xray client: one local SOCKS inbound on 127.0.0.1, one VLESS + Reality outbound.
  $stream = [ordered]@{
    network = $L.type; security = 'reality'
    realitySettings = [ordered]@{ serverName = $L.sni; fingerprint = $Fp; publicKey = $L.pbk; password = $L.pbk; shortId = $L.sid; spiderX = '' }
  }
  if ($L.type -eq 'xhttp') { $stream.xhttpSettings = [ordered]@{ path = $L.path; mode = $L.mode } }
  $user = [ordered]@{ id = $L.id; encryption = 'none' }
  if ($L.flow) { $user.flow = $L.flow }
  $cfg = [ordered]@{
    log = @{ loglevel = 'warning' }
    inbounds = @( [ordered]@{ listen = '127.0.0.1'; port = $Port; protocol = 'socks'; settings = @{ udp = $false } } )
    outbounds = @( [ordered]@{ protocol = 'vless'; tag = 'proxy'
                    settings = @{ vnext = @( [ordered]@{ address = $L.host; port = $L.port; users = @( $user ) } ) }
                    streamSettings = $stream } )
  }
  return ($cfg | ConvertTo-Json -Depth 12)
}
function New-SingBoxConfig($L, [string]$Fp, [int]$Port) {
  # sing-box client (the router's engine family): one local mixed inbound on 127.0.0.1, one VLESS + Reality + uTLS
  # outbound, the shape mac/diagnose-links.sh uses. Vision links only (upstream sing-box has no XHTTP).
  $ob = [ordered]@{ type = 'vless'; tag = 'proxy'; server = $L.host; server_port = $L.port; uuid = $L.id }
  if ($L.flow) { $ob.flow = $L.flow }
  $ob.tls = [ordered]@{ enabled = $true; server_name = $L.sni
                        utls = [ordered]@{ enabled = $true; fingerprint = $Fp }
                        reality = [ordered]@{ enabled = $true; public_key = $L.pbk; short_id = $L.sid } }
  $cfg = [ordered]@{
    log = @{ level = 'warn' }
    inbounds = @( [ordered]@{ type = 'mixed'; tag = 'in'; listen = '127.0.0.1'; listen_port = $Port } )
    outbounds = @( $ob )
  }
  return ($cfg | ConvertTo-Json -Depth 12)
}

function Start-Client([string]$Kind, [string]$Exe, $L, [string]$Fp, [int]$Port, [string]$Dir, [string]$Tag, [int]$WaitSec = 10) {
  # Starts xray or sing-box as a local proxy. The config holds the client ID: it is deleted as soon as the port
  # answers (or the wait ends). Returns proc, up, out/err log paths.
  $cfgPath = Join-Path $Dir ("client-{0}.json" -f $Tag)
  if ($Kind -eq 'sing-box') { Write-NoBom $cfgPath (New-SingBoxConfig $L $Fp $Port) } else { Write-NoBom $cfgPath (New-ClientConfig $L $Fp $Port) }
  $outLog = Join-Path $Dir ("{0}-{1}.out.log" -f $Kind, $Tag)
  $errLog = Join-Path $Dir ("{0}-{1}.err.log" -f $Kind, $Tag)
  $p = Start-Process -FilePath $Exe -ArgumentList @('run', '-c', "`"$cfgPath`"") -PassThru -NoNewWindow -RedirectStandardOutput $outLog -RedirectStandardError $errLog
  $up = $false
  $until = (Get-Date).AddSeconds($WaitSec)
  while ((Get-Date) -lt $until) {
    if (Test-Tcp '127.0.0.1' $Port 300) { $up = $true; break }
    if ($p.HasExited) { break }
    Start-Sleep -Milliseconds 300
  }
  Remove-Item $cfgPath -Force -ErrorAction SilentlyContinue
  return [pscustomobject]@{ proc = $p; up = $up; out = $outLog; err = $errLog; kind = $Kind }
}
function Stop-Client($c) { if ($c -and $c.proc -and -not $c.proc.HasExited) { try { $c.proc.Kill() } catch { } } }
function Get-ClientTail($c, $L, [int]$n = 5) {
  # Last log lines of a client, with the client ID masked.
  $t = @(Get-Content $c.err -Tail $n -ErrorAction SilentlyContinue) + @(Get-Content $c.out -Tail $n -ErrorAction SilentlyContinue)
  $r = @()
  foreach ($x in $t) { if ($x) { $r += ($x -replace [regex]::Escape($L.id), (Mask $L.id)) } }
  return $r
}
function Write-Summary-Safe([string]$Root) {
  # Rewrites evidence\SUMMARY-<time>.txt from all evidence files; never breaks the caller.
  try { & (Join-Path $Root 'write-summary.ps1') -Quiet } catch { Write-Host ('(summary not written: ' + $_.Exception.Message + ')') }
}
