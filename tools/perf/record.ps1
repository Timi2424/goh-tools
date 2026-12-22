# record.ps1 - performance recorder for Gates of Hell.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/perf/record.ps1 [-Out <folder>] [-Step 1]
#
# Waits for call_to_arms.exe, then once per step records the game's CPU load (in total and
# the BUSIEST THREAD - 100 = one full core, the usual GEM2 bottleneck: simulation/AI on one
# thread), the game's memory, and nvidia-smi in the same sample (GPU load, VRAM, clock,
# power). When the game closes it copies game.log and runs summarize.ps1 (one line per
# battle, from 'Starting "multi/<map>..."' to 'GameThreadStop').
# It does not measure frame times (use PresentMon or the NVIDIA overlay for that).
param([string]$Out = (Join-Path $PSScriptRoot '..\..\data\perf'), [double]$Step = 1.0, [string]$Process = 'call_to_arms')
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
Write-Host 'recorder: waiting for call_to_arms.exe (start the game)...'
$p = $null
while (-not $p) { $p = Get-Process $Process -ErrorAction SilentlyContinue | Select-Object -First 1; if (-not $p) { Start-Sleep -Seconds 2 } }
$start = $p.StartTime
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$csv = Join-Path $Out "perf-$stamp.csv"
Write-Host "recorder: game running since $($start.ToString('HH:mm:ss')), writing $csv"
$hasNv = [bool](Get-Command nvidia-smi -ErrorAction SilentlyContinue); if (-not $hasNv) { Write-Host 'recorder: no nvidia-smi (the GPU will not be measured)' }
$inv = [Globalization.CultureInfo]::InvariantCulture
$header = 'time,t_game_s,cpu_game_pct_core,thread_max,thread_max_id,thread_2,threads_over_50,ram_mb,threads,gpu,vram_mb,clock_mhz,power_w'
[IO.File]::WriteAllText($csv, $header + "`r`n")
$prev = @{}; foreach ($th in $p.Threads) { try { $prev[$th.Id] = $th.TotalProcessorTime.TotalMilliseconds } catch {} }
$prevTot = $p.TotalProcessorTime.TotalMilliseconds; $prevT = Get-Date
while (-not $p.HasExited) {
        Start-Sleep -Milliseconds ([int](1000 * $Step))
        try { $p.Refresh() } catch { break }
        if ($p.HasExited) { break }
        $now = Get-Date; $dt = ($now - $prevT).TotalMilliseconds; if ($dt -le 0) { continue }
        try { $tot = $p.TotalProcessorTime.TotalMilliseconds } catch { break }
        $cpu = 100 * ($tot - $prevTot) / $dt
        $d = New-Object System.Collections.Generic.List[object]; $cur = @{}
        foreach ($th in $p.Threads) {
            try { $ms = $th.TotalProcessorTime.TotalMilliseconds } catch { continue }
            $cur[$th.Id] = $ms
            if ($prev.ContainsKey($th.Id)) { $d.Add([pscustomobject]@{ id = $th.Id; v = 100 * ($ms - $prev[$th.Id]) / $dt }) }
        }
        $s = @($d | Sort-Object v -Descending)
        $m1 = if ($s.Count -gt 0) { $s[0].v } else { 0 }; $id1 = if ($s.Count -gt 0) { $s[0].id } else { 0 }; $m2 = if ($s.Count -gt 1) { $s[1].v } else { 0 }
        $over = @($s | Where-Object { $_.v -gt 50 }).Count
        $ram = [math]::Round($p.PrivateMemorySize64 / 1MB)
        # GPU: one query per sample (nvidia-smi -l -f in the background did not flush its file before being killed)
        $g = ',,,'; if ($hasNv) { $o = & nvidia-smi --query-gpu=utilization.gpu,memory.used,clocks.gr,power.draw --format=csv,noheader,nounits 2>$null | Select-Object -First 1; if ($o) { $g = ($o -replace '\s', '') } }
        $l = [string]::Format($inv, '{0},{1:0},{2:0.0},{3:0.0},{4},{5:0.0},{6},{7},{8},{9}', $now.ToString('HH:mm:ss'), ($now - $start).TotalSeconds, $cpu, $m1, $id1, $m2, $over, $ram, $cur.Count, $g)
        [IO.File]::AppendAllText($csv, $l + "`r`n")
        $prev = $cur; $prevTot = $tot; $prevT = $now
    }
Write-Host 'recorder: the game has closed'
Start-Sleep -Seconds 3
$log = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\gates of hell\log\game.log'
$copy = Join-Path $Out "game-$stamp.log"
if (Test-Path $log) { Copy-Item $log $copy }
& (Join-Path $PSScriptRoot 'summarize.ps1') -Perf $csv -Log $copy
