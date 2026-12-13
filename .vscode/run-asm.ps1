param(
    [Parameter(Mandatory = $true)]
    [string]$SourceFile
)

$ErrorActionPreference = "Stop"

# Refresh PATH so newly installed toolchains work even without restarting the IDE
$env:Path = [System.Environment]::GetEnvironmentVariable("Path", "User") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "Machine")
if (Test-Path "C:\winlibs-mingw64\lib\gcc") {
    $env:GCC_EXEC_PREFIX = "C:/winlibs-mingw64/lib/gcc/"
}

$dir = Split-Path -Parent $SourceFile
$leaf = Split-Path -Leaf $SourceFile
$name = [System.IO.Path]::GetFileNameWithoutExtension($SourceFile)
$obj = "$name.obj"
$elf = "$name.elf"
$exe = "$name.exe"

$content = Get-Content -Raw -Path $SourceFile
$isArm = $content -match '(?im)(^\s*(swi|svc|bx|ldr|str|ldm|stm)\b|\b(r[0-7]|lr)\b|,\s*#(-?\d+|0x[0-9a-f]+)|\.(arm|thumb|syntax)\b)'
$isGas = $content -match '(?m)^\s*\.(global|globl|text|data|section)\b'
$hasMain = $content -match '(?m)(^\s*main\s*:|\b(global|\.global|\.globl)\s+main\b)'

Push-Location $dir
try {
    if ($isArm) {
        Write-Host "[ARM32] Assembling $leaf..." -ForegroundColor Cyan
        & arm-none-eabi-as -g $leaf -o $obj
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Build failed (exit code $LASTEXITCODE)." -ForegroundColor Red
            exit $LASTEXITCODE
        }

        & arm-none-eabi-ld $obj -o $elf
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Link failed (exit code $LASTEXITCODE)." -ForegroundColor Red
            exit $LASTEXITCODE
        }

        Write-Host "[ARM32 RUN] $elf" -ForegroundColor Green
        $armRunner = Join-Path $PSScriptRoot "arm-run.py"
        $pyExe = if (Test-Path "C:\Python314\python.exe") { "C:\Python314\python.exe" } else { "python" }
        & $pyExe $armRunner $elf
        $runExit = $LASTEXITCODE
        Write-Host "`n[EXIT CODE] $runExit" -ForegroundColor Yellow
        exit 0
    }

    if ($isGas) {
        Write-Host "[GAS x86-64] Assembling $leaf..." -ForegroundColor Cyan
        if ($hasMain) {
            & gcc -x assembler $leaf -o $exe
        } else {
            & gcc -x assembler $leaf -nostdlib -e _start -lkernel32 -o $exe
        }
    } else {
        Write-Host "[NASM x86-64] Assembling $leaf..." -ForegroundColor Cyan
        & nasm -f win64 $leaf -o $obj
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

        if ($hasMain) {
            & gcc $obj -o $exe
        } else {
            & ld $obj -e _start -lkernel32 -o $exe
        }
    }

    if ($LASTEXITCODE -ne 0) {
        Write-Host "Build failed (exit code $LASTEXITCODE)." -ForegroundColor Red
        exit $LASTEXITCODE
    }

    Write-Host "[RUN] .\$exe" -ForegroundColor Green
    & ".\$exe"
    $runExit = $LASTEXITCODE
    Write-Host "`n[EXIT CODE] $runExit" -ForegroundColor Yellow
} finally {
    Pop-Location
}
