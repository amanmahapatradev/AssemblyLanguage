param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$SourceFile,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

if ($ExtraArgs -and $ExtraArgs.Count -gt 0) {
    $SourceFile = (@($SourceFile) + $ExtraArgs) -join " "
}
$SourceFile = $SourceFile.Trim('"').Trim("'")

$ErrorActionPreference = "Stop"

# Refresh PATH so newly installed toolchains work even without restarting the IDE
$env:Path = [System.Environment]::GetEnvironmentVariable("Path", "User") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "Machine")
if (Test-Path "C:\winlibs-mingw64\lib\gcc") {
    $env:GCC_EXEC_PREFIX = "C:/winlibs-mingw64/lib/gcc/"
}

$dir = Split-Path -Parent $SourceFile
$leaf = Split-Path -Leaf $SourceFile

# Single shared build output folder (avoids creating .obj/.elf/.exe per .asm file)
$buildDir = Join-Path $PSScriptRoot "build"
if (-not (Test-Path $buildDir)) {
    New-Item -ItemType Directory -Path $buildDir | Out-Null
}
$obj = Join-Path $buildDir "program.obj"
$elf = Join-Path $buildDir "program.elf"
$exe = Join-Path $buildDir "program.exe"

$content = Get-Content -Raw -Path $SourceFile
$isArm = $content -match '(?im)(^\s*(swi|svc|bx|ldr|str|ldm|stm)\b|\b(r[0-7]|lr)\b|,\s*#(-?\d+|0x[0-9a-f]+)|\.(arm|thumb|syntax)\b)'
$isGas = $content -match '(?m)^\s*\.(global|globl|text|data|section)\b'
$hasMain = $content -match '(?m)(^\s*main\s*:|\b(global|\.global|\.globl)\s+main\b)'

Push-Location $dir
try {
    if ($isArm) {
        Write-Host "[ARM32] Assembling $leaf -> .vscode\build\program.elf..." -ForegroundColor Cyan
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

        Write-Host "[ARM32 RUN] program.elf" -ForegroundColor Green
        $armRunner = Join-Path $PSScriptRoot "arm-run.py"
        $pyExe = if (Test-Path "C:\Python314\python.exe") { "C:\Python314\python.exe" } else { "python" }
        & $pyExe $armRunner $elf
        $runExit = $LASTEXITCODE
        Write-Host "`n[EXIT CODE] $runExit" -ForegroundColor Yellow
        exit 0
    }

    if ($isGas) {
        Write-Host "[GAS x86-64] Assembling $leaf -> .vscode\build\program.exe..." -ForegroundColor Cyan
        if ($hasMain) {
            & gcc -x assembler $leaf -o $exe
        } else {
            & gcc -x assembler $leaf -nostdlib -e _start -lkernel32 -o $exe
        }
    } else {
        Write-Host "[NASM x86-64] Assembling $leaf -> .vscode\build\program.exe..." -ForegroundColor Cyan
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

    Write-Host "[RUN] program.exe" -ForegroundColor Green
    & $exe
    $runExit = $LASTEXITCODE
    Write-Host "`n[EXIT CODE] $runExit" -ForegroundColor Yellow
} finally {
    Pop-Location
}
