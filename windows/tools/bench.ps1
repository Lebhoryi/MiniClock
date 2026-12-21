#requires -Version 5.1
<#
.SYNOPSIS
    MiniClock for Windows benchmark / footprint check.

.DESCRIPTION
    Launches MiniClock (or -ExePath), waits for startup to settle, then samples
    idle CPU, memory, handles, threads and loaded DLL modules.  Prints a PASS/FAIL
    summary.  Only the process launched by this script is stopped on cleanup.

    Idle CPU is reported on a single-core basis:
        avg CPU % = CPU_time_delta_ms / wall_elapsed_ms * 100
    (i.e. 100% means one logical core fully busy; it is NOT divided by the
    number of logical processors).

.PARAMETER ExePath
    Path to MiniClock.exe.  Defaults to <repo>\windows\dist\MiniClock.exe
    resolved relative to this script.

.PARAMETER IdleSeconds
    Seconds to sample idle CPU after warmup (default 10).

.PARAMETER WarmupSeconds
    Seconds to wait after launch before measuring (default 3).
#>
[CmdletBinding()]
param(
    [string]$ExePath = '',
    [int]$IdleSeconds = 10,
    [double]$WarmupSeconds = 3.0
)

$ErrorActionPreference = 'Stop'

# --- Thresholds -------------------------------------------------------------
$MaxExeBytes        = 200 * 1024      # 200 KB
$MaxPrivateBytes    = 10 * 1024 * 1024 # 10 MB
$MaxIdleCpuPercent  = 0.5             # single-core %

function Write-Fail {
    param([string]$Message)
    Write-Host ("[FAIL] " + $Message) -ForegroundColor Red
}

function Write-Pass {
    param([string]$Message)
    Write-Host ("[PASS] " + $Message) -ForegroundColor Green
}

if ($IdleSeconds -le 0) {
    Write-Fail "IdleSeconds must be greater than 0."
    exit 2
}
if ($WarmupSeconds -lt 0) {
    Write-Fail "WarmupSeconds must not be negative."
    exit 2
}

# --- Resolve exe path -------------------------------------------------------
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ExePath)) {
    $ExePath = Join-Path $scriptDir '..\dist\MiniClock.exe'
}
try {
    $exeFull = (Resolve-Path -LiteralPath $ExePath -ErrorAction Stop).Path
} catch {
    Write-Fail "Executable not found: $ExePath"
    Write-Host "Build the Windows app first or pass -ExePath <path-to-MiniClock.exe>."
    exit 2
}
if (-not (Test-Path -LiteralPath $exeFull -PathType Leaf)) {
    Write-Fail "Executable not found (not a file): $exeFull"
    exit 2
}

$procName = [System.IO.Path]::GetFileNameWithoutExtension($exeFull)

Write-Host "=== MiniClock Windows Benchmark ==="
Write-Host ("Executable : {0}" -f $exeFull)

# --- Warn about already-running instances (never kill them) -----------------
try {
    $existing = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
    if ($existing.Count -gt 0) {
        $existingIds = ($existing | ForEach-Object { $_.Id }) -join ', '
        Write-Host ("[WARN] An existing {0} process is already running (PID: {1})." -f $procName, $existingIds) -ForegroundColor Yellow
        Write-Host "[WARN] Existing processes will NOT be touched; only the newly launched PID is measured." -ForegroundColor Yellow
    }
} catch {
    Write-Host ("[WARN] Could not enumerate existing processes: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
}

# --- Launch -----------------------------------------------------------------
$proc = $null
$launchedId = $null
$exitCode = 0

try {
    try {
        $proc = Start-Process -FilePath $exeFull -PassThru -ErrorAction Stop
    } catch {
        Write-Fail ("Failed to launch executable: {0}" -f $_.Exception.Message)
        exit 3
    }
    if ($null -eq $proc -or $null -eq $proc.Id) {
        Write-Fail "Start-Process did not return a process handle."
        exit 3
    }
    $launchedId = [int]$proc.Id
    Write-Host ("PID        : {0}" -f $launchedId)
    Write-Host ("Warmup     : {0:F1} s" -f $WarmupSeconds)
    Write-Host ("Idle sample: {0} s (no user interaction)" -f $IdleSeconds)

    # --- Warmup -------------------------------------------------------------
    if ($WarmupSeconds -gt 0) {
        Start-Sleep -Milliseconds ([int]($WarmupSeconds * 1000))
    }
    $proc.Refresh()
    if ($proc.HasExited) {
        Write-Fail ("Process exited during warmup (exit code {0})." -f $proc.ExitCode)
        $exitCode = 4
    } else {
        $p = Get-Process -Id $launchedId -ErrorAction Stop

        # Startup CPU: cumulative CPU time from process start to end of warmup.
        $startupCpuMs = $p.TotalProcessorTime.TotalMilliseconds

        # --- Static / snapshot metrics --------------------------------------
        $exeInfo = Get-Item -LiteralPath $exeFull
        $exeBytes = [int64]$exeInfo.Length
        $exeKb = $exeBytes / 1024.0
        $sha256 = (Get-FileHash -LiteralPath $exeFull -Algorithm SHA256).Hash

        $workingSet = [int64]$p.WorkingSet64
        $privateBytes = [int64]$p.PrivateMemorySize64
        $peakWorkingSet = [int64]$p.PeakWorkingSet64
        $handleCount = [int]$p.HandleCount
        $threadCount = @($p.Threads).Count

        # --- Idle CPU sampling ----------------------------------------------
        $cpuBefore = $p.TotalProcessorTime
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        Start-Sleep -Seconds $IdleSeconds
        $sw.Stop()
        $elapsedMs = $sw.Elapsed.TotalMilliseconds

        # Re-fetch process (it may have exited on its own during sampling).
        $pAfter = Get-Process -Id $launchedId -ErrorAction SilentlyContinue
        if ($null -eq $pAfter) {
            Write-Fail ("Process exited during idle sampling (before sample end).")
            $exitCode = 4
        } else {
            $cpuAfter = $pAfter.TotalProcessorTime
            $cpuDeltaMs = ($cpuAfter - $cpuBefore).TotalMilliseconds
            if ($cpuDeltaMs -lt 0) { $cpuDeltaMs = 0.0 }
            if ($elapsedMs -le 0) { $elapsedMs = 1.0 }
            $idleCpuPct = ($cpuDeltaMs / $elapsedMs) * 100.0

            # --- Loaded modules ---------------------------------------------
            $modulePaths = @()
            $moduleReadError = $null
            try {
                $pMods = Get-Process -Id $launchedId -ErrorAction Stop
                $modulePaths = @($pMods.Modules | ForEach-Object { $_.FileName } | Where-Object { $_ })
            } catch {
                $moduleReadError = $_.Exception.Message
            }

            $winDir = $env:SystemRoot
            if ([string]::IsNullOrWhiteSpace($winDir)) { $winDir = $env:WINDIR }
            if ([string]::IsNullOrWhiteSpace($winDir)) { $winDir = 'C:\Windows' }
            $winPrefix = ($winDir.TrimEnd('\') + '\').ToLowerInvariant()
            $exeLower = $exeFull.ToLowerInvariant()

            # Runtime DLL names that should never appear in a lean native app.
            $runtimePattern = '(?i)(libgcc|libstdc\+\+|libwinpthread|libgomp|python\d*\.(dll|exe)|node\.(dll|exe)|cygwin|msys-|mingw)'

            $unexpected = New-Object System.Collections.Generic.List[string]
            $nonSystem = New-Object System.Collections.Generic.List[string]
            foreach ($mod in $modulePaths) {
                $modName = [System.IO.Path]::GetFileName($mod)
                $lower = $mod.ToLowerInvariant()
                # Process.Modules may list the main executable itself; skip it.
                if ($lower -eq $exeLower) { continue }
                $isSystemPath = $lower.StartsWith($winPrefix)
                $isRuntimeName = [System.Text.RegularExpressions.Regex]::IsMatch($modName, $runtimePattern)
                if (-not $isSystemPath) {
                    $nonSystem.Add($mod)
                    if ($unexpected -notcontains $mod) { $unexpected.Add($mod) }
                } elseif ($isRuntimeName) {
                    if ($unexpected -notcontains $mod) { $unexpected.Add($mod) }
                }
            }

            # --- Report metrics ---------------------------------------------
            Write-Host ""
            Write-Host "[Binary]"
            Write-Host ("  Size   : {0} bytes ({1:F1} KB)" -f $exeBytes, $exeKb)
            Write-Host ("  SHA256 : {0}" -f $sha256)
            Write-Host ""
            Write-Host "[Process snapshot]"
            Write-Host ("  Working set      : {0:F1} MB ({1} bytes)" -f ($workingSet / 1MB), $workingSet)
            Write-Host ("  Private memory   : {0:F2} MB ({1} bytes)" -f ($privateBytes / 1MB), $privateBytes)
            Write-Host ("  Peak working set : {0:F1} MB ({1} bytes)" -f ($peakWorkingSet / 1MB), $peakWorkingSet)
            Write-Host ("  Handles          : {0}" -f $handleCount)
            Write-Host ("  Threads          : {0}" -f $threadCount)
            Write-Host ("  Startup CPU (start to end of {0:F1}s warmup): {1:F1} ms" -f $WarmupSeconds, $startupCpuMs)
            Write-Host ""
            Write-Host "[Idle CPU]"
            Write-Host ("  CPU time delta   : {0:F1} ms" -f $cpuDeltaMs)
            Write-Host ("  Wall elapsed     : {0:F1} ms" -f $elapsedMs)
            Write-Host ("  Average CPU      : {0:F3}% (single-core: deltaMs / elapsedMs * 100)" -f $idleCpuPct)
            Write-Host ""
            Write-Host "[Loaded modules]"
            if ($null -ne $moduleReadError) {
                Write-Host ("  [WARN] Could not enumerate modules: {0}" -f $moduleReadError) -ForegroundColor Yellow
            }
            $dllCount = @($modulePaths | Where-Object { $_.ToLowerInvariant() -ne $exeLower }).Count
            Write-Host ("  Total DLL modules: {0}" -f $dllCount)
            if ($nonSystem.Count -eq 0) {
                Write-Host "  Non-Windows DLLs : none"
            } else {
                Write-Host ("  Non-Windows DLLs : {0}" -f $nonSystem.Count)
                foreach ($m in $nonSystem) { Write-Host ("    - {0}" -f $m) }
            }
            if ($unexpected.Count -eq 0) {
                Write-Host "  Flagged DLLs     : none"
            } else {
                Write-Host ("  Flagged DLLs     : {0}" -f $unexpected.Count)
                foreach ($m in $unexpected) { Write-Host ("    ! {0}" -f $m) }
            }
            Write-Host ""

            # --- Evaluate thresholds ---------------------------------------
            $checks = @()
            $exePass = ($exeBytes -le $MaxExeBytes)
            $checks += [pscustomobject]@{
                Result = $(if ($exePass) { 'PASS' } else { 'FAIL' })
                Metric = 'Exe size'
                Value  = ("{0:F1} KB" -f $exeKb)
                Limit  = ("<= {0:F1} KB" -f ($MaxExeBytes / 1024.0))
            }
            $privPass = ($privateBytes -le $MaxPrivateBytes)
            $checks += [pscustomobject]@{
                Result = $(if ($privPass) { 'PASS' } else { 'FAIL' })
                Metric = 'Private memory'
                Value  = ("{0:F2} MB" -f ($privateBytes / 1MB))
                Limit  = ("<= {0:F1} MB" -f ($MaxPrivateBytes / 1MB))
            }
            $cpuPass = ($idleCpuPct -le $MaxIdleCpuPercent)
            $checks += [pscustomobject]@{
                Result = $(if ($cpuPass) { 'PASS' } else { 'FAIL' })
                Metric = 'Idle CPU'
                Value  = ("{0:F3}%" -f $idleCpuPct)
                Limit  = ("<= {0:F1}%" -f $MaxIdleCpuPercent)
            }
            $dllPass = ($unexpected.Count -eq 0) -and ($null -eq $moduleReadError)
            $checks += [pscustomobject]@{
                Result = $(if ($dllPass) { 'PASS' } else { 'FAIL' })
                Metric = 'Unexpected DLLs'
                Value  = ("{0}" -f $unexpected.Count)
                Limit  = '0'
            }
            if ($null -ne $moduleReadError) {
                $checks += [pscustomobject]@{
                    Result = 'FAIL'
                    Metric = 'Module enumeration'
                    Value  = 'unreadable'
                    Limit  = 'readable'
                }
            }

            $allPass = $true
            Write-Host "[Checks]"
            Write-Host ("  {0,-6} {1,-20} {2,-18} {3}" -f 'Result', 'Metric', 'Value', 'Limit')
            Write-Host ("  {0,-6} {1,-20} {2,-18} {3}" -f '------', '------', '-----', '-----')
            foreach ($c in $checks) {
                Write-Host ("  {0,-6} {1,-20} {2,-18} {3}" -f $c.Result, $c.Metric, $c.Value, $c.Limit)
                if ($c.Result -ne 'PASS') { $allPass = $false }
            }
            Write-Host ""
            if ($allPass) {
                Write-Pass "Overall: PASS"
                $exitCode = 0
            } else {
                Write-Fail "Overall: FAIL"
                $exitCode = 1
            }
        }
    }
} catch {
    Write-Fail ("Unexpected error: {0}" -f $_.Exception.Message)
    $exitCode = 5
} finally {
    # Stop only the process launched by this script.
    if ($null -ne $launchedId) {
        try {
            $stillRunning = Get-Process -Id $launchedId -ErrorAction SilentlyContinue
            if ($null -ne $stillRunning) {
                Stop-Process -Id $launchedId -Force -ErrorAction SilentlyContinue
                Write-Host ("Cleanup: stopped launched PID {0}." -f $launchedId)
            } else {
                Write-Host ("Cleanup: launched PID {0} had already exited." -f $launchedId)
            }
        } catch {
            # Process is gone or inaccessible; never touch any other process.
        }
    }
}

exit $exitCode
