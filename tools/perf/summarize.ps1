# summarize.ps1 - summary of a record.ps1 measurement: every battle separately (game.log:
# '[hh:mm:ss] Starting "multi/<map>:<mode>"' up to 'GameThreadStop'; log time counts from the
# game start, like the recorder's t_game_s - they agree to ~2 s).
#   thread max = the busiest game thread, % of one core (median / p95); >= 90 for much of a
#                battle = the game waits on one thread (the CPU), a faster GPU will not help
#   gpu        = GPU load from nvidia-smi (median / p95); >= 95 = the GPU is the limit
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/perf/summarize.ps1 -Perf perf-X.csv [-Log game.log]
param([Parameter(Mandatory)] [string]$Perf, [string]$Log)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
function Get-Number([string]$s) { $v = 0.0; if ([double]::TryParse($s.Trim(), [Globalization.NumberStyles]::Float, $inv, [ref]$v)) { $v } else { $null } }
function Get-Quantile($l, [double]$q) { $a = @($l | Where-Object { $null -ne $_ } | Sort-Object); if ($a.Count -eq 0) { return $null }; $a[[math]::Min($a.Count - 1, [int][math]::Floor($q * $a.Count))] }
function Get-Seconds([string]$hms) { $p = $hms.Split(':'); 3600 * [int]$p[0] + 60 * [int]$p[1] + [int]$p[2] }

$rows = @(Import-Csv $Perf)
if ($rows.Count -eq 0) { Write-Host "summarize: $Perf is empty"; return }
# segments: battles from the log, the rest = menu/loading
$seg = New-Object System.Collections.Generic.List[object]
if ($Log -and (Test-Path $Log)) { $cur = $null
    foreach ($l in Get-Content $Log) {
        $m = [regex]::Match($l, '^\[(\d+:\d\d:\d\d)\] Starting "([^":]+)'); if ($m.Success) { if ($cur) { $cur.to = Get-Seconds $m.Groups[1].Value; $seg.Add($cur) }; $cur = [pscustomobject]@{ map = ($m.Groups[2].Value -replace '^.*/', ''); from = Get-Seconds $m.Groups[1].Value; to = 1e9 }; continue }
        $m = [regex]::Match($l, '^\[(\d+:\d\d:\d\d)\] GameThreadStop'); if ($m.Success -and $cur) { $cur.to = Get-Seconds $m.Groups[1].Value; $seg.Add($cur); $cur = $null } }
    if ($cur) { $seg.Add($cur) } }
$result = New-Object System.Collections.Generic.List[string]
$result.Add(('{0,-26} {1,6} {2,15} {3,10} {4,15} {5,10} {6,8} {7,8}  {8}' -f 'segment', 'min', 'thread max p50/p95', 'thread>=90', 'gpu p50/p95', 'gpu>=95', 'RAM GB', 'VRAM GB', 'verdict'))
$describe = {
    param([string]$name, $w)
    if ($w.Count -lt 5) { return }
    $wm = @($w | ForEach-Object { Get-Number $_.thread_max }); $g = @($w | ForEach-Object { Get-Number "$($_.gpu)" } | Where-Object { $null -ne $_ })
    $vr = @($w | ForEach-Object { Get-Number "$($_.vram_mb)" } | Where-Object { $null -ne $_ }); $ram = @($w | ForEach-Object { Get-Number $_.ram_mb })
    $pw = 100 * @($wm | Where-Object { $_ -ge 90 }).Count / $wm.Count; $pg = if ($g.Count) { 100 * @($g | Where-Object { $_ -ge 95 }).Count / $g.Count } else { $null }
    $g50 = Get-Quantile $g 0.5; $verdict = if ($pw -ge 30 -and ($null -eq $g50 -or $g50 -lt 80)) { 'CPU: one game thread' } elseif ($null -ne $pg -and $pg -ge 30) { 'GPU' } else { 'headroom' }
    $result.Add(('{0,-26} {1,6:0.0} {2,7:0}/{3,-7:0} {4,9:0}% {5,7}/{6,-7} {7,9}% {8,8:0.0} {9,8}  {10}' -f $name, ($w.Count / 60), (Get-Quantile $wm 0.5), (Get-Quantile $wm 0.95), $pw,
        $(if ($null -ne $g50) { '{0:0}' -f $g50 } else { '-' }), $(if ($g.Count) { '{0:0}' -f (Get-Quantile $g 0.95) } else { '-' }), $(if ($null -ne $pg) { '{0:0}' -f $pg } else { '-' }),
        (($ram | Measure-Object -Maximum).Maximum / 1024), $(if ($vr.Count) { '{0:0.0}' -f (($vr | Measure-Object -Maximum).Maximum / 1024) } else { '-' }), $verdict))
}
$inBattle = @{}
foreach ($o in $seg) { $w = @($rows | Where-Object { $t = [double]$_.t_game_s; $t -ge $o.from -and $t -lt $o.to }); foreach ($x in $w) { $inBattle[$x.time] = 1 }; & $describe $o.map $w }
& $describe 'outside battles (menu, loading)' @($rows | Where-Object { -not $inBattle.ContainsKey($_.time) })
if ($seg.Count -eq 0) { $result.Add('(no battles in the log - everything summarized as "outside battles")') }
$result.Add('thread max: % of one core for the busiest game thread; thread>=90 / gpu>=95: % of the segment. Frame times are not measured.')
$txt = [IO.Path]::ChangeExtension($Perf, '.txt'); $result | Set-Content -Encoding utf8 $txt; $result | ForEach-Object { Write-Host $_ }
Write-Host "summary: $txt"
