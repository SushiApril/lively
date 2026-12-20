[CmdletBinding()]
param(
    [string] $Label = 'baseline',
    [ValidateRange(0, 600)] [int] $WarmupSeconds = 30,
    [ValidateRange(5, 3600)] [int] $DurationSeconds = 60,
    [ValidateRange(1, 30)] [int] $IntervalSeconds = 2,
    [string] $OutputDirectory,
    [int] $RootProcessId = 0,
    [switch] $SkipGpu,
    [switch] $SelfTest
)

# Read-only sampler. No process termination, settings changes, or uploads.
$ErrorActionPreference = 'Stop'

function Get-ProcessIdentity($Process) {
    '{0}:{1}' -f $Process.ProcessId, $Process.CreationDate
}

function Get-ProcessTree($Processes, $RootIds, $PreviouslySeen) {
    # Remember still-running descendants even if a launcher exits. Creation time
    # protects against PID reuse between snapshots.
    $included = @{}
    foreach ($p in $Processes) {
        if (($RootIds -contains [int]$p.ProcessId) -or
            $PreviouslySeen.ContainsKey((Get-ProcessIdentity $p))) {
            $included[[int]$p.ProcessId] = $p
        }
    }
    do {
        $changed = $false
        foreach ($p in $Processes) {
            if (!$included.ContainsKey([int]$p.ProcessId) -and
                $included.ContainsKey([int]$p.ParentProcessId)) {
                $parent = $included[[int]$p.ParentProcessId]
                if ($p.CreationDate -ge $parent.CreationDate) {
                    $included[[int]$p.ProcessId] = $p
                    $changed = $true
                }
            }
        }
    } while ($changed)
    @($included.Values)
}

function Get-Percentile($Values, [double] $Percentile) {
    $sorted = @($Values | Where-Object { $null -ne $_ } | Sort-Object)
    if (!$sorted.Count) { return $null }
    $index = [Math]::Max(0, [Math]::Ceiling($Percentile * $sorted.Count) - 1)
    [Math]::Round([double]$sorted[$index], 3)
}

function Get-Mean($Values) {
    $valid = @($Values | Where-Object { $null -ne $_ })
    if (!$valid.Count) { return $null }
    [Math]::Round([double]($valid | Measure-Object -Average).Average, 3)
}

function Get-GpuSample($ProcessIds) {
    if ($SkipGpu) { return @{ EngineMaxPercent = $null; DedicatedMiB = $null; SharedMiB = $null } }
    try {
        $sample = Get-Counter -Counter @(
            '\GPU Engine(*)\Utilization Percentage',
            '\GPU Process Memory(*)\Dedicated Usage',
            '\GPU Process Memory(*)\Shared Usage'
        ) -ErrorAction Stop
        $engines = @{}; $dedicated = 0.0; $shared = 0.0
        foreach ($counter in $sample.CounterSamples) {
            if ($counter.InstanceName -notmatch '^pid_(\d+)_(.+)$') { continue }
            $processId = [int]$Matches[1]; $engine = $Matches[2]
            if ($ProcessIds -notcontains $processId) { continue }
            if ($counter.Path -match 'utilization percentage$') {
                # Sum only on the same adapter/engine; different engines can run in parallel.
                $engines[$engine] = [double]$engines[$engine] + $counter.CookedValue
            } elseif ($counter.Path -match 'dedicated usage$') {
                $dedicated += $counter.CookedValue
            } elseif ($counter.Path -match 'shared usage$') {
                $shared += $counter.CookedValue
            }
        }
        $maxEngine = if ($engines.Count) { ($engines.Values | Measure-Object -Maximum).Maximum } else { 0 }
        return @{
            EngineMaxPercent = [Math]::Round([Math]::Min(100, $maxEngine), 3)
            DedicatedMiB = [Math]::Round($dedicated / 1MB, 3)
            SharedMiB = [Math]::Round($shared / 1MB, 3)
        }
    } catch {
        Write-Warning "GPU performance counters unavailable: $($_.Exception.Message)"
        return @{ EngineMaxPercent = $null; DedicatedMiB = $null; SharedMiB = $null }
    }
}

if ($SelfTest) {
    $now = [DateTime]::UtcNow
    $test = @(
        [pscustomobject]@{ProcessId=10; ParentProcessId=1; CreationDate=$now},
        [pscustomobject]@{ProcessId=11; ParentProcessId=10; CreationDate=$now.AddSeconds(1)},
        [pscustomobject]@{ProcessId=12; ParentProcessId=11; CreationDate=$now.AddSeconds(2)},
        [pscustomobject]@{ProcessId=13; ParentProcessId=10; CreationDate=$now.AddSeconds(-1)},
        [pscustomobject]@{ProcessId=14; ParentProcessId=1; CreationDate=$now}
    )
    $tree = @(Get-ProcessTree $test @(10) @{})
    if ((@($tree.ProcessId | Sort-Object) -join ',') -ne '10,11,12') { throw 'Tree discovery test failed' }
    $seen = @{}; $seen[(Get-ProcessIdentity $test[2])] = $true
    $orphan = @(Get-ProcessTree @($test[2],$test[4]) @() $seen)
    if ($orphan.Count -ne 1 -or $orphan[0].ProcessId -ne 12) { throw 'Orphan retention test failed' }
    if ((Get-Percentile @(4,1,3,2) 0.5) -ne 2) { throw 'Percentile test failed' }
    if ((Get-Mean @(1,$null,3)) -ne 2) { throw 'Mean test failed' }
    Write-Output 'PASS: process tree, unrelated processes, stale parent, orphan retention, percentile, mean.'
    return
}

if ($Label -notmatch '^[a-zA-Z0-9_.-]+$') { throw 'Label must contain only letters, digits, dots, dashes or underscores.' }
if (!$OutputDirectory) { $OutputDirectory = Join-Path $PSScriptRoot 'results' }
$initial = @(Get-CimInstance -ClassName Win32_Process)
$roots = @(if ($RootProcessId) {
    $initial | Where-Object { $_.ProcessId -eq $RootProcessId }
} else {
    $initial | Where-Object { $_.Name -ieq 'Lively.exe' }
})
if ($roots.Count -ne 1) { throw "Expected exactly one Lively core process; found $($roots.Count). Start Lively in your interactive session or supply -RootProcessId." }
$root = $roots[0]
$rootKey = Get-ProcessIdentity $root
$logicalCpus = [Environment]::ProcessorCount
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$run = Join-Path $OutputDirectory ("{0}-{1}" -f $Label, (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $run | Out-Null
Write-Host "Warmup: $WarmupSeconds s. Keep the intended desktop/UI state unchanged."
Start-Sleep -Seconds $WarmupSeconds

$processRows = [System.Collections.Generic.List[object]]::new()
$totals = [System.Collections.Generic.List[object]]::new()
$previous = @{}
$seen = @{}
$previousTime = $null
$clock = [Diagnostics.Stopwatch]::StartNew()
while ($clock.Elapsed.TotalSeconds -le $DurationSeconds -or !$totals.Count) {
    $snapshot = @(Get-CimInstance -ClassName Win32_Process)
    $timestamp = $clock.Elapsed.TotalSeconds
    if (!(($snapshot | Where-Object { (Get-ProcessIdentity $_) -eq $rootKey }))) {
        throw 'The Lively core exited or restarted. This run is invalid; rerun with a stable core process.'
    }
    $tree = @(Get-ProcessTree $snapshot @([int]$root.ProcessId) $seen)
    $current = @{}
    $cpuSum = 0.0; $cpuKnown = 0; $workingSet = 0.0; $privateBytes = 0.0
    foreach ($p in $tree) {
        $key = Get-ProcessIdentity $p
        $cpuTicks = [double]$p.KernelModeTime + [double]$p.UserModeTime
        $current[$key] = $cpuTicks
        $seen[$key] = $true
        $cpu = $null
        if ($null -ne $previousTime -and $previous.ContainsKey($key)) {
            $cpu = [Math]::Max(0, ($cpuTicks - $previous[$key]) / 1e7 / ($timestamp - $previousTime) / $logicalCpus * 100)
            $cpuSum += $cpu
            $cpuKnown++
        }
        $ws = [double]$p.WorkingSetSize / 1MB
        $pb = [double]$p.PrivatePageCount / 1MB
        $workingSet += $ws; $privateBytes += $pb
        $processRows.Add([pscustomobject]@{
            ElapsedSeconds = [Math]::Round($timestamp,3); PID = $p.ProcessId
            Name = $p.Name; ParentPID = $p.ParentProcessId
            WorkingSetMiB = [Math]::Round($ws,3); PrivateBytesMiB = [Math]::Round($pb,3)
            CpuPercentOfMachine = if ($null -ne $cpu) { [Math]::Round($cpu,3) } else { $null }
        })
    }
    $gpu = Get-GpuSample @($tree.ProcessId)
    $totals.Add([pscustomobject]@{
        ElapsedSeconds = [Math]::Round($timestamp,3); ProcessCount = $tree.Count
        WorkingSetMiB = [Math]::Round($workingSet,3); PrivateBytesMiB = [Math]::Round($privateBytes,3)
        # First sample and process churn cannot be compared over the full interval.
        CpuPercentOfMachine = if ($cpuKnown -eq $tree.Count -and $previous.Count -eq $tree.Count -and $tree.Count) { [Math]::Round($cpuSum,3) } else { $null }
        PeakGpuEnginePercent = $gpu.EngineMaxPercent; DedicatedGpuMiB = $gpu.DedicatedMiB; SharedGpuMiB = $gpu.SharedMiB
    })
    $previous = $current; $previousTime = $timestamp
    $sleep = [Math]::Min($IntervalSeconds - ($clock.Elapsed.TotalSeconds - $timestamp), $DurationSeconds - $clock.Elapsed.TotalSeconds)
    if ($sleep -gt 0) { Start-Sleep -Milliseconds ([int]($sleep*1000)) }
}
$clock.Stop()
$totals | Export-Csv (Join-Path $run 'samples.csv') -NoTypeInformation
$processRows | Export-Csv (Join-Path $run 'processes.csv') -NoTypeInformation
$summary = [ordered]@{
    Label = $Label; Timestamp = (Get-Date).ToString('o')
    WarmupSeconds = $WarmupSeconds; RequestedDurationSeconds = $DurationSeconds
    ActualDurationSeconds = [Math]::Round($clock.Elapsed.TotalSeconds,3)
    LogicalProcessors = $logicalCpus; SampleCount = $totals.Count
    CpuValidSampleCount = @($totals | Where-Object { $null -ne $_.CpuPercentOfMachine }).Count
    GpuValidSampleCount = @($totals | Where-Object { $null -ne $_.PeakGpuEnginePercent }).Count
    CoreVersion = $null
}
try { $summary.CoreVersion = (Get-Item -LiteralPath $root.ExecutablePath).VersionInfo.FileVersion } catch {}
foreach ($metric in @('WorkingSetMiB','PrivateBytesMiB','CpuPercentOfMachine','PeakGpuEnginePercent','DedicatedGpuMiB','SharedGpuMiB')) {
    $values = @($totals | ForEach-Object { $_.$metric })
    $summary[$metric] = @{ Mean = Get-Mean $values; P50 = Get-Percentile $values 0.5; P95 = Get-Percentile $values 0.95; Max = Get-Percentile $values 1 }
}
$summary | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $run 'summary.json') -Encoding UTF8
$summary | ConvertTo-Json -Depth 5
Write-Host "Saved local measurements in $run"
