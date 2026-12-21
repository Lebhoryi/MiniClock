#requires -Version 5.1
<#
.SYNOPSIS
    Compile and run the MiniClock renderer microbenchmark (render_bench.c).

.DESCRIPTION
    Compiles windows/tools/render_bench.c with zig cc targeting
    x86_64-windows-gnu into windows/build/render_bench.exe (gitignored) and
    runs it.  Exits nonzero if compilation or execution fails.

    Zig is located on PATH first, then at the Python ziglang package fallback
    path used by windows/build.sh.
#>
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $scriptDir '..\..')).Path
$sourcePath = Join-Path $repoRoot 'windows\tools\render_bench.c'
$srcDir = Join-Path $repoRoot 'windows\src'
$buildDir = Join-Path $repoRoot 'windows\build'
$outExe = Join-Path $buildDir 'render_bench.exe'

if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
    Write-Host ("[FAIL] Source not found: {0}" -f $sourcePath) -ForegroundColor Red
    exit 2
}

$zig = $null
$zigCmd = Get-Command zig -ErrorAction SilentlyContinue
if ($null -ne $zigCmd -and $zigCmd.Source) {
    $zig = $zigCmd.Source
} else {
    $fallback = 'C:\Users\12813\AppData\Local\Programs\Python\Python314\Lib\site-packages\ziglang\zig.exe'
    if (Test-Path -LiteralPath $fallback -PathType Leaf) {
        $zig = $fallback
    }
}
if ($null -eq $zig) {
    Write-Host "[FAIL] zig not found on PATH or at the ziglang package fallback path." -ForegroundColor Red
    exit 2
}

if (-not (Test-Path -LiteralPath $buildDir -PathType Container)) {
    New-Item -ItemType Directory -Path $buildDir -Force | Out-Null
}
$env:ZIG_GLOBAL_CACHE_DIR = Join-Path $buildDir 'cache'

Write-Host "=== MiniClock Render Microbenchmark ==="
Write-Host ("Zig    : {0}" -f $zig)
Write-Host ("Source : {0}" -f $sourcePath)
Write-Host ("Output : {0}" -f $outExe)

$compileArgs = @(
    'cc',
    '-target', 'x86_64-windows-gnu',
    '-std=c11',
    '-Os',
    '-s',
    '-I', $srcDir,
    $sourcePath,
    '-lgdi32',
    '-o', $outExe
)

try {
    & $zig @compileArgs
} catch {
    Write-Host ("[FAIL] Failed to execute zig: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 3
}
if ($LASTEXITCODE -ne 0) {
    Write-Host ("[FAIL] Compilation failed (zig exit code {0})." -f $LASTEXITCODE) -ForegroundColor Red
    exit 3
}
if (-not (Test-Path -LiteralPath $outExe -PathType Leaf)) {
    Write-Host ("[FAIL] Compiler did not produce {0}." -f $outExe) -ForegroundColor Red
    exit 3
}

Write-Host ""
& $outExe
$runExit = $LASTEXITCODE
if ($runExit -ne 0) {
    Write-Host ("[FAIL] render_bench.exe exited with code {0}." -f $runExit) -ForegroundColor Red
    exit 4
}

Write-Host ""
Write-Host "[PASS] Render microbenchmark completed."
exit 0
