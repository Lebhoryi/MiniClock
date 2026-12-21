#requires -Version 5.1
<#
.SYNOPSIS
    MiniClock for Windows benchmark / footprint check.

.DESCRIPTION
    Launches MiniClock (or -ExePath), waits for startup to settle, then samples
    idle CPU, memory, handles, threads and loaded DLL modules.  Prints a PASS/FAIL
    summary.  Only the process launched by this script is stopped on cleanup.

    Startup is measured by polling EnumWindows for a "MiniClock" window owned by
    the launched PID (5 ms polling, 10 s timeout).  windowAppearMs is measured
    from just before Start-Process, so it includes PowerShell/Start-Process
    overhead and the polling interval.

    Startup CPU is measured for the app UI thread (the "MiniClock" window thread,
    opened with OpenThread(THREAD_QUERY_LIMITED_INFORMATION) and read with
    GetThreadTimes) both at window appearance and after the warmup.  This
    isolates the app from CPU consumed by injected third-party DLL threads
    (security/audio hooks).  Process TotalProcessorTime is also reported as
    informational only.

    Idle CPU is measured primarily for the app UI thread with GetThreadTimes.
    Fallbacks: process TotalProcessorTime (with a clear note).

    CPU % is reported on a single-core basis:
        avg CPU % = CPU_time_delta_ms / wall_elapsed_ms * 100
    (i.e. 100% means one logical core fully busy; it is NOT divided by the
    number of logical processors).

    Non-Windows DLL modules are informational warnings unless they look like a
    runtime that should not have been linked (libgcc, libstdc++, libwinpthread,
    python, node, electron, webview2loader, msvcp, vcruntime); those FAIL as
    "Unexpected runtime DLL".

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
# App UI thread CPU through warmup (kernel+user). Intended to catch gross
# startup regressions while tolerating host security/window-manager overhead.
# A lean build on a clean host is expected to be a few ms, but on this test host
# CreateWindowExW itself adds ~110-200 ms of kernel CPU on the UI thread (even
# for an empty window), and running from a path scanned by Qianxin LHShield
# raises it to ~500-580 ms via injected UI-thread hooks. 20 ms would fail the
# unoptimized baseline here; renderer performance is measured precisely by
# tools/bench_render.ps1 / render_bench.c instead.
$MaxStartupUiCpuMs  = 750.0

function Write-Fail {
    param([string]$Message)
    Write-Host ("[FAIL] " + $Message) -ForegroundColor Red
}

function Write-Pass {
    param([string]$Message)
    Write-Host ("[PASS] " + $Message) -ForegroundColor Green
}

# --- Win32 P/Invoke helpers: window lookup by PID + per-thread CPU -----------
if (-not ('McBenchNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;

public static class McBenchNative {
    [StructLayout(LayoutKind.Sequential)]
    private struct FILETIME {
        public uint dwLowDateTime;
        public uint dwHighDateTime;
    }

    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll", EntryPoint = "EnumWindows", SetLastError = true)]
    private static extern bool NativeEnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll", EntryPoint = "GetClassNameW", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern int NativeGetClassNameW(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("user32.dll", EntryPoint = "GetWindowThreadProcessId", SetLastError = true)]
    private static extern uint NativeGetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("kernel32.dll", EntryPoint = "OpenThread", SetLastError = true)]
    private static extern IntPtr NativeOpenThread(uint dwDesiredAccess, bool bInheritHandle, uint dwThreadId);

    [DllImport("kernel32.dll", EntryPoint = "GetThreadTimes", SetLastError = true)]
    private static extern bool NativeGetThreadTimes(IntPtr hThread, out FILETIME lpCreationTime, out FILETIME lpExitTime, out FILETIME lpKernelTime, out FILETIME lpUserTime);

    [DllImport("kernel32.dll", EntryPoint = "CloseHandle", SetLastError = true)]
    private static extern bool NativeCloseHandle(IntPtr hObject);

    // Returns the thread id of the window whose class matches className and
    // whose owning process id matches expectedPid; otherwise returns 0.
    // Uses EnumWindows (no title lookup), so multiple instances are distinguished
    // strictly by PID.
    public static int FindWindowThreadIdByPid(string className, int expectedPid) {
        int foundTid = 0;
        NativeEnumWindows(delegate(IntPtr hWnd, IntPtr lParam) {
            uint pid;
            uint tid = NativeGetWindowThreadProcessId(hWnd, out pid);
            if (pid != (uint)expectedPid) return true;
            StringBuilder sb = new StringBuilder(256);
            int len = NativeGetClassNameW(hWnd, sb, sb.Capacity);
            if (len > 0 && sb.ToString() == className) {
                foundTid = (int)tid;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return foundTid;
    }

    // THREAD_QUERY_LIMITED_INFORMATION (0x0800), falling back to
    // THREAD_QUERY_INFORMATION (0x0040).
    public static IntPtr OpenThreadForCpuQuery(uint threadId) {
        IntPtr h = NativeOpenThread(0x0800, false, threadId);
        if (h == IntPtr.Zero) h = NativeOpenThread(0x0040, false, threadId);
        return h;
    }

    // Kernel + user CPU time in milliseconds, or -1 on failure.
    public static double GetThreadCpuMs(IntPtr hThread) {
        FILETIME creation, exit, kernel, user;
        if (!NativeGetThreadTimes(hThread, out creation, out exit, out kernel, out user)) return -1.0;
        long kt = ((long)kernel.dwHighDateTime << 32) | kernel.dwLowDateTime;
        long ut = ((long)user.dwHighDateTime << 32) | user.dwLowDateTime;
        return (kt + ut) / 10000.0;
    }

    public static void CloseHandleSafe(IntPtr h) {
        if (h != IntPtr.Zero) NativeCloseHandle(h);
    }
}
'@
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
$threadHandle = [IntPtr]::Zero
$windowPollIntervalMs = 5
$windowWaitTimeoutMs = 10000

try {
    $startupSw = [System.Diagnostics.Stopwatch]::StartNew()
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

    # --- Wait for the app window (EnumWindows by PID, 5 ms poll) ------------
    $windowAppearMs = $null
    $windowFound = $false
    $uiThreadId = 0
    while ($startupSw.ElapsedMilliseconds -lt $windowWaitTimeoutMs) {
        if ($proc.HasExited) { break }
        $winTid = [McBenchNative]::FindWindowThreadIdByPid('MiniClock', $launchedId)
        if ($winTid -gt 0) {
            $windowAppearMs = $startupSw.Elapsed.TotalMilliseconds
            $uiThreadId = [int]$winTid
            $windowFound = $true
            break
        }
        Start-Sleep -Milliseconds $windowPollIntervalMs
    }

    if (-not $windowFound) {
        if ($proc.HasExited) {
            Write-Fail ("Process exited before the 'MiniClock' window appeared (exit code {0})." -f $proc.ExitCode)
        } else {
            Write-Fail ("Timed out after {0} ms waiting for the 'MiniClock' window." -f $windowWaitTimeoutMs)
        }
        $exitCode = 6
    } else {
        # --- Open the window thread immediately and sample startup CPU ------
        $threadHandle = [McBenchNative]::OpenThreadForCpuQuery([uint32]$uiThreadId)
        $uiCpuAtAppearMs = -1.0
        if ($threadHandle -ne [IntPtr]::Zero) {
            $uiCpuAtAppearMs = [McBenchNative]::GetThreadCpuMs($threadHandle)
        } else {
            Write-Host ("[WARN] OpenThread failed for window TID {0}." -f $uiThreadId) -ForegroundColor Yellow
        }

        # --- Warmup: wait until WarmupSeconds from just before launch ------
        $warmupTargetMs = $WarmupSeconds * 1000.0
        $remainingMs = $warmupTargetMs - $startupSw.Elapsed.TotalMilliseconds
        if ($remainingMs -gt 0) {
            Start-Sleep -Milliseconds ([int][Math]::Ceiling($remainingMs))
        }
        $proc.Refresh()
        if ($proc.HasExited) {
            Write-Fail ("Process exited during warmup (exit code {0})." -f $proc.ExitCode)
            $exitCode = 4
        } else {
            $p = Get-Process -Id $launchedId -ErrorAction Stop

            # UI thread CPU after warmup (same handle opened at appearance).
            $uiCpuAfterWarmupMs = -1.0
            if ($threadHandle -ne [IntPtr]::Zero) {
                $uiCpuAfterWarmupMs = [McBenchNative]::GetThreadCpuMs($threadHandle)
            }
            $processCpuAfterWarmupMs = $p.TotalProcessorTime.TotalMilliseconds

            $uiStartupCpuMs = $uiCpuAfterWarmupMs
            $uiStartupCpuMode = 'thread'
            if ($uiStartupCpuMs -lt 0) {
                Write-Host "[WARN] GetThreadTimes unavailable for UI thread; falling back to process TotalProcessorTime for startup CPU (includes injected DLL threads)." -ForegroundColor Yellow
                $uiStartupCpuMs = $processCpuAfterWarmupMs
                $uiStartupCpuMode = 'process'
            }

            # --- Static / snapshot metrics ----------------------------------
            $exeInfo = Get-Item -LiteralPath $exeFull
            $exeBytes = [int64]$exeInfo.Length
            $exeKb = $exeBytes / 1024.0
            $sha256 = (Get-FileHash -LiteralPath $exeFull -Algorithm SHA256).Hash

            $workingSet = [int64]$p.WorkingSet64
            $privateBytes = [int64]$p.PrivateMemorySize64
            $peakWorkingSet = [int64]$p.PeakWorkingSet64
            $handleCount = [int]$p.HandleCount
            $threadCount = @($p.Threads).Count

            # --- Idle CPU sampling ------------------------------------------
            $cpuBefore = $p.TotalProcessorTime
            $uiCpuBefore = -1.0
            if ($threadHandle -ne [IntPtr]::Zero) {
                $uiCpuBefore = [McBenchNative]::GetThreadCpuMs($threadHandle)
            }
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
                $procIdleCpuPct = ($cpuDeltaMs / $elapsedMs) * 100.0

                # App UI thread CPU (fall back to process total if GetThreadTimes failed).
                $uiDeltaMs = $null
                $uiIdleCpuPct = $null
                $uiCpuMode = 'process'
                if ($threadHandle -ne [IntPtr]::Zero -and $uiCpuBefore -ge 0) {
                    $uiCpuAfter = [McBenchNative]::GetThreadCpuMs($threadHandle)
                    if ($uiCpuAfter -ge 0) {
                        $uiDeltaMs = $uiCpuAfter - $uiCpuBefore
                        if ($uiDeltaMs -lt 0) { $uiDeltaMs = 0.0 }
                        $uiIdleCpuPct = ($uiDeltaMs / $elapsedMs) * 100.0
                        $uiCpuMode = 'thread'
                    }
                }
                if ($null -eq $uiIdleCpuPct) {
                    Write-Host "[WARN] GetThreadTimes unavailable; using process TotalProcessorTime for app UI thread idle CPU (includes injected DLL threads)." -ForegroundColor Yellow
                    $uiDeltaMs = $cpuDeltaMs
                    $uiIdleCpuPct = $procIdleCpuPct
                    $uiCpuMode = 'process'
                }

                # --- Loaded modules -----------------------------------------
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

                # Runtime DLL names that a lean native app must not have linked.
                $runtimePattern = '(?i)^(libgcc|libstdc\+\+|libwinpthread|python\d*|node|electron|webview2loader|msvcp\d+|vcruntime\d+).*\.(dll|exe)$'

                $runtimeDlls = New-Object System.Collections.Generic.List[string]
                $thirdPartyDlls = New-Object System.Collections.Generic.List[string]
                foreach ($mod in $modulePaths) {
                    $modName = [System.IO.Path]::GetFileName($mod)
                    $lower = $mod.ToLowerInvariant()
                    # Process.Modules may list the main executable itself; skip it.
                    if ($lower -eq $exeLower) { continue }
                    $isSystemPath = $lower.StartsWith($winPrefix)
                    $isRuntimeName = [System.Text.RegularExpressions.Regex]::IsMatch($modName, $runtimePattern)
                    if ($isRuntimeName) {
                        if ($runtimeDlls -notcontains $mod) { $runtimeDlls.Add($mod) }
                    } elseif (-not $isSystemPath) {
                        if ($thirdPartyDlls -notcontains $mod) { $thirdPartyDlls.Add($mod) }
                    }
                }

                # --- Report metrics -----------------------------------------
                Write-Host ""
                Write-Host "[Binary]"
                Write-Host ("  Size   : {0} bytes ({1:F1} KB)" -f $exeBytes, $exeKb)
                Write-Host ("  SHA256 : {0}" -f $sha256)
                Write-Host ""
                Write-Host "[Startup]"
                Write-Host ("  Window appear time : {0:F1} ms (from just before Start-Process; includes PowerShell/Start-Process overhead and {1} ms polling)" -f $windowAppearMs, $windowPollIntervalMs)
                Write-Host ("  Window thread      : TID {0} (EnumWindows by PID, class 'MiniClock')" -f $uiThreadId)
                if ($uiCpuAtAppearMs -ge 0) {
                    Write-Host ("  UI thread CPU (at window appear) : {0:F2} ms" -f $uiCpuAtAppearMs)
                } else {
                    Write-Host "  UI thread CPU (at window appear) : unavailable" -ForegroundColor Yellow
                }
                if ($uiCpuAfterWarmupMs -ge 0) {
                    Write-Host ("  UI thread CPU after {0:F1} s warmup : {1:F2} ms (primary app startup CPU)" -f $WarmupSeconds, $uiCpuAfterWarmupMs)
                } else {
                    Write-Host ("  UI thread CPU after {0:F1} s warmup : unavailable" -f $WarmupSeconds) -ForegroundColor Yellow
                }
                Write-Host ("  Process total CPU after warmup (includes injected/system threads): {0:F1} ms" -f $processCpuAfterWarmupMs)
                Write-Host ""
                Write-Host "[Process snapshot]"
                Write-Host ("  Working set      : {0:F1} MB ({1} bytes)" -f ($workingSet / 1MB), $workingSet)
                Write-Host ("  Private memory   : {0:F2} MB ({1} bytes)" -f ($privateBytes / 1MB), $privateBytes)
                Write-Host ("  Peak working set : {0:F1} MB ({1} bytes)" -f ($peakWorkingSet / 1MB), $peakWorkingSet)
                Write-Host ("  Handles          : {0}" -f $handleCount)
                Write-Host ("  Threads          : {0}" -f $threadCount)
                Write-Host ("  Process total CPU (start to end of {0:F1}s warmup; includes injected/system threads): {1:F1} ms" -f $WarmupSeconds, $processCpuAfterWarmupMs)
                Write-Host ""
                Write-Host "[Idle CPU]"
                Write-Host ("  App UI thread target   : TID {0} (window 'MiniClock' thread via EnumWindows by PID)" -f $uiThreadId)
                if ($uiCpuMode -eq 'thread') {
                    Write-Host ("  App UI thread idle CPU : {0:F2} ms / {1:F1} ms -> {2:F3}% (single-core)" -f $uiDeltaMs, $elapsedMs, $uiIdleCpuPct)
                } else {
                    Write-Host ("  App UI thread idle CPU : {0:F2} ms / {1:F1} ms -> {2:F3}% [fallback: process total, includes injected DLL threads]" -f $uiDeltaMs, $elapsedMs, $uiIdleCpuPct) -ForegroundColor Yellow
                }
                Write-Host ("  Process total CPU (includes injected DLL threads): {0:F2} ms / {1:F1} ms -> {2:F3}% (single-core)" -f $cpuDeltaMs, $elapsedMs, $procIdleCpuPct)
                Write-Host ""
                Write-Host "[Loaded modules]"
                if ($null -ne $moduleReadError) {
                    Write-Host ("  [WARN] Could not enumerate modules: {0}" -f $moduleReadError) -ForegroundColor Yellow
                }
                $dllCount = @($modulePaths | Where-Object { $_.ToLowerInvariant() -ne $exeLower }).Count
                Write-Host ("  Total DLL modules: {0}" -f $dllCount)
                if ($runtimeDlls.Count -eq 0) {
                    Write-Host "  Unexpected runtime DLLs: none"
                } else {
                    Write-Host ("  Unexpected runtime DLLs: {0} [FAIL]" -f $runtimeDlls.Count) -ForegroundColor Red
                    foreach ($m in $runtimeDlls) { Write-Host ("    ! {0}" -f $m) -ForegroundColor Red }
                }
                if ($thirdPartyDlls.Count -eq 0) {
                    Write-Host "  Non-Windows / injected DLLs (informational): none"
                } else {
                    Write-Host ("  Non-Windows / injected DLLs (informational): {0}" -f $thirdPartyDlls.Count) -ForegroundColor Yellow
                    foreach ($m in $thirdPartyDlls) { Write-Host ("    - {0}" -f $m) -ForegroundColor Yellow }
                }
                Write-Host ""

                # --- Evaluate thresholds -----------------------------------
                $checks = @()
                $exePass = ($exeBytes -le $MaxExeBytes)
                $checks += [pscustomobject]@{
                    Result = $(if ($exePass) { 'PASS' } else { 'FAIL' })
                    Metric = 'Exe size'
                    Value  = ("{0:F1} KB" -f $exeKb)
                    Limit  = ("<= {0:F1} KB" -f ($MaxExeBytes / 1024.0))
                }
                $startupPass = ($uiStartupCpuMode -eq 'thread' -and $uiStartupCpuMs -ge 0 -and $uiStartupCpuMs -le $MaxStartupUiCpuMs)
                if ($uiStartupCpuMode -eq 'thread' -and $uiStartupCpuMs -ge 0) {
                    $startupValue = ("{0:F2} ms" -f $uiStartupCpuMs)
                } else {
                    $startupValue = 'unavailable'
                }
                $checks += [pscustomobject]@{
                    Result = $(if ($startupPass) { 'PASS' } else { 'FAIL' })
                    Metric = 'App UI thread startup CPU'
                    Value  = $startupValue
                    Limit  = ("<= {0:F1} ms" -f $MaxStartupUiCpuMs)
                }
                $privPass = ($privateBytes -le $MaxPrivateBytes)
                $checks += [pscustomobject]@{
                    Result = $(if ($privPass) { 'PASS' } else { 'FAIL' })
                    Metric = 'Private memory'
                    Value  = ("{0:F2} MB" -f ($privateBytes / 1MB))
                    Limit  = ("<= {0:F1} MB" -f ($MaxPrivateBytes / 1MB))
                }
                $cpuPass = ($uiIdleCpuPct -le $MaxIdleCpuPercent)
                $checks += [pscustomobject]@{
                    Result = $(if ($cpuPass) { 'PASS' } else { 'FAIL' })
                    Metric = 'App UI thread idle CPU'
                    Value  = ("{0:F3}%" -f $uiIdleCpuPct)
                    Limit  = ("<= {0:F1}%" -f $MaxIdleCpuPercent)
                }
                $runtimePass = ($runtimeDlls.Count -eq 0)
                $checks += [pscustomobject]@{
                    Result = $(if ($runtimePass) { 'PASS' } else { 'FAIL' })
                    Metric = 'Unexpected runtime DLL'
                    Value  = ("{0}" -f $runtimeDlls.Count)
                    Limit  = '0'
                }
                $checks += [pscustomobject]@{
                    Result = 'INFO'
                    Metric = 'Non-Windows DLLs (info)'
                    Value  = ("{0}" -f $thirdPartyDlls.Count)
                    Limit  = 'informational'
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
                Write-Host ("  {0,-6} {1,-26} {2,-14} {3}" -f 'Result', 'Metric', 'Value', 'Limit')
                Write-Host ("  {0,-6} {1,-26} {2,-14} {3}" -f '------', '------', '-----', '-----')
                foreach ($c in $checks) {
                    Write-Host ("  {0,-6} {1,-26} {2,-14} {3}" -f $c.Result, $c.Metric, $c.Value, $c.Limit)
                    if ($c.Result -eq 'FAIL') { $allPass = $false }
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
    }
} catch {
    Write-Fail ("Unexpected error: {0}" -f $_.Exception.Message)
    $exitCode = 5
} finally {
    if ($threadHandle -ne [IntPtr]::Zero) {
        try { [McBenchNative]::CloseHandleSafe($threadHandle) } catch { }
        $threadHandle = [IntPtr]::Zero
    }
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
