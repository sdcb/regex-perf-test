param(
    [string]$DataPath = "data/test.data",
    [string]$ManifestPath = "data/manifest.json",
    [int]$SizeMB = 1024,
    [int]$Iterations = 3,
    [int]$Warmup = 1,
    [switch]$Regenerate
)

$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $false

$Root = $PSScriptRoot
if (-not $Root) {
    $Root = (Get-Location).Path
}

function Join-Root([string]$Path) {
    if ([System.IO.Path]::IsPathRooted($Path)) {
        return $Path
    }
    return Join-Path $Root $Path
}

function Invoke-Checked([scriptblock]$Command, [string]$Name) {
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "$Name failed with exit code $LASTEXITCODE"
    }
}

function Invoke-Captured([string]$Name, [string]$Command, [string[]]$Arguments) {
    Write-Host "Running $Name..."
    $output = & $Command @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $text = ($output | Out-String).Trim()
        throw "$Name failed with exit code $LASTEXITCODE`n$text"
    }
    $jsonLine = $output | Where-Object { $_ -is [string] -and $_.TrimStart().StartsWith("{") } | Select-Object -Last 1
    if (-not $jsonLine) {
        $text = ($output | Out-String).Trim()
        throw "$Name did not emit JSON output`n$text"
    }
    return $jsonLine
}

function Write-Report($Rows, [string]$Path, $Manifest) {
    $lines = @(
        "# Regex Benchmark Report",
        "",
        "Generated: $(Get-Date -Format o)",
        "",
        "Dataset: ``$($Manifest.dataset)``",
        "",
        "- Bytes: $($Manifest.bytes)",
        "- Lines: $($Manifest.lines)",
        "- Expected matches: $($Manifest.expected_matches)",
        "- Pattern: ``$($Manifest.pattern)``",
        "- Seed: $($Manifest.seed)",
        "- Iterations: $Iterations",
        "- Warmup: $Warmup",
        "",
        "| Case | Engine | Version | Avg ms | Read ms | Matches | Iteration ms |",
        "|---|---|---:|---:|---:|---:|---|"
    )
    foreach ($row in $Rows | Sort-Object avg_ms) {
        $iter = (@($row.iteration_ms) | ForEach-Object { "{0:N3}" -f [double]$_ }) -join ", "
        $lines += "| $($row.case) | $($row.engine) | $($row.version) | $("{0:N3}" -f [double]$row.avg_ms) | $("{0:N3}" -f [double]$row.read_ms) | $($row.matches) | $iter |"
    }
    Set-Content -Path $Path -Value $lines -Encoding UTF8
}

$DataPath = Join-Root $DataPath
$ManifestPath = Join-Root $ManifestPath
$BuildDir = Join-Path $Root "build"
$ResultsDir = Join-Path $Root "results"
$VcpkgRoot = "C:\_\3rd\vcpkg\installed\x64-windows"
$MingwBin = "D:\_\3rd\mingw64-ucrt\bin"
$VsVars = "C:\Program Files\Microsoft Visual Studio\18\Enterprise\VC\Auxiliary\Build\vcvars64.bat"

New-Item -ItemType Directory -Path (Split-Path $DataPath) -Force | Out-Null
New-Item -ItemType Directory -Path (Split-Path $ManifestPath) -Force | Out-Null
New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null
New-Item -ItemType Directory -Path $ResultsDir -Force | Out-Null

$ShouldGenerate = $Regenerate -or -not (Test-Path -Path $DataPath) -or -not (Test-Path -Path $ManifestPath)
if (-not $ShouldGenerate -and (Test-Path -Path $ManifestPath)) {
    $ExistingManifest = Get-Content -Path $ManifestPath -Raw | ConvertFrom-Json
    if ([int]$ExistingManifest.size_mb_requested -ne $SizeMB) {
        $ShouldGenerate = $true
    }
}

if ($ShouldGenerate) {
    Write-Host "Generating dataset..."
    Invoke-Checked {
        python (Join-Path $Root "tools/gen_data.py") `
            --output $DataPath `
            --manifest $ManifestPath `
            --size-mb $SizeMB
    } "dataset generation"
} else {
    Write-Host "Using existing dataset: $DataPath"
}

$Manifest = Get-Content -Path $ManifestPath -Raw | ConvertFrom-Json
$Expected = [int64]$Manifest.expected_matches

if (-not (Test-Path -Path $VsVars)) {
    throw "Visual Studio vcvars64.bat not found: $VsVars"
}
if (-not (Test-Path -Path (Join-Path $VcpkgRoot "include\pcre2.h"))) {
    throw "PCRE2 headers not found under $VcpkgRoot"
}
if (-not (Test-Path -Path (Join-Path $MingwBin "g++.exe"))) {
    throw "MinGW g++.exe not found under $MingwBin"
}

Write-Host "Building C++ with MSVC..."
$MsvcDir = Join-Path $BuildDir "msvc"
New-Item -ItemType Directory -Path $MsvcDir -Force | Out-Null
$MsvcCmd = Join-Path $MsvcDir "build-msvc.cmd"
$CppSrc = Join-Path $Root "src/cpp/bench.cpp"
$MsvcExe = Join-Path $MsvcDir "bench-msvc.exe"
$MsvcObj = Join-Path $MsvcDir "bench.obj"
@(
    "@echo off",
    "call `"$VsVars`"",
    "cl /nologo /std:c++20 /O2 /EHsc /DHAVE_PCRE2 /I`"$VcpkgRoot\include`" `"$CppSrc`" /Fo`"$MsvcObj`" /Fe`"$MsvcExe`" /link /LIBPATH:`"$VcpkgRoot\lib`" pcre2-8.lib"
) | Set-Content -Path $MsvcCmd -Encoding ASCII
Invoke-Checked { & cmd /d /c $MsvcCmd } "MSVC build"

Write-Host "Building C++ with MinGW..."
$MingwDir = Join-Path $BuildDir "mingw"
New-Item -ItemType Directory -Path $MingwDir -Force | Out-Null
$MingwExe = Join-Path $MingwDir "bench-mingw.exe"
$env:PATH = "$MingwBin;$env:PATH"
Invoke-Checked {
    & (Join-Path $MingwBin "g++.exe") -std=c++23 -O3 -Wall $CppSrc -o $MingwExe
} "MinGW build"

Write-Host "Building Go..."
$GoDir = Join-Path $BuildDir "go"
New-Item -ItemType Directory -Path $GoDir -Force | Out-Null
$GoExe = Join-Path $GoDir "bench-go.exe"
Push-Location (Join-Path $Root "src/go")
try {
    Invoke-Checked { go build -o $GoExe . } "Go build"
} finally {
    Pop-Location
}

Write-Host "Building .NET..."
$DotNetProject = Join-Path $Root "src/dotnet/DotNetRegexBench.csproj"
Invoke-Checked { dotnet build $DotNetProject -c Release -nologo } ".NET build"
$DotNetDll = Join-Path $Root "src/dotnet/bin/Release/net10.0/DotNetRegexBench.dll"

$env:PATH = "$VcpkgRoot\bin;$MingwBin;$env:PATH"
$CommonArgs = @("--data", $DataPath, "--expected", "$Expected", "--iterations", "$Iterations", "--warmup", "$Warmup")

$caseSpecs = @(
    @{ Name = "msvc-std"; Command = $MsvcExe; Args = @("--case", "msvc-std") + $CommonArgs },
    @{ Name = "mingw-std"; Command = $MingwExe; Args = @("--case", "mingw-std") + $CommonArgs },
    @{ Name = "pcre2"; Command = $MsvcExe; Args = @("--case", "pcre2") + $CommonArgs },
    @{ Name = "pcre2-jit"; Command = $MsvcExe; Args = @("--case", "pcre2-jit") + $CommonArgs },
    @{ Name = "python-re"; Command = "python"; Args = @((Join-Path $Root "src/python/bench.py"), "--case", "python-re") + $CommonArgs },
    @{ Name = "go-regexp"; Command = $GoExe; Args = @("--case", "go-regexp") + $CommonArgs },
    @{ Name = "dotnet-regex"; Command = "dotnet"; Args = @($DotNetDll, "--case", "dotnet-regex") + $CommonArgs },
    @{ Name = "dotnet-compiled"; Command = "dotnet"; Args = @($DotNetDll, "--case", "dotnet-compiled") + $CommonArgs },
    @{ Name = "dotnet-generated"; Command = "dotnet"; Args = @($DotNetDll, "--case", "dotnet-generated") + $CommonArgs },
    @{ Name = "dotnet-nonbacktracking"; Command = "dotnet"; Args = @($DotNetDll, "--case", "dotnet-nonbacktracking") + $CommonArgs }
)

$rawPath = Join-Path $ResultsDir "raw.jsonl"
if (Test-Path -Path $rawPath) {
    Remove-Item -Path $rawPath -Force
}

$rows = New-Object System.Collections.Generic.List[object]
foreach ($spec in $caseSpecs) {
    $jsonLine = Invoke-Captured $spec.Name $spec.Command ([string[]]$spec.Args)
    Add-Content -Path $rawPath -Value $jsonLine -Encoding UTF8
    $row = $jsonLine | ConvertFrom-Json
    if ([int64]$row.matches -ne $Expected) {
        throw "$($spec.Name) produced $($row.matches) matches, expected $Expected"
    }
    $rows.Add($row)
}

$csvRows = foreach ($row in $rows) {
    [pscustomobject]@{
        case = $row.case
        engine = $row.engine
        version = $row.version
        lines = $row.lines
        read_ms = [math]::Round([double]$row.read_ms, 3)
        avg_ms = [math]::Round([double]$row.avg_ms, 3)
        matches = $row.matches
        iteration_ms = (@($row.iteration_ms) | ForEach-Object { "{0:N3}" -f [double]$_ }) -join ";"
    }
}

$csvPath = Join-Path $ResultsDir "results.csv"
$reportPath = Join-Path $ResultsDir "report.md"
$csvRows | Sort-Object avg_ms | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8
Write-Report $rows $reportPath $Manifest

Write-Host ""
Write-Host "Done."
Write-Host "CSV: $csvPath"
Write-Host "Report: $reportPath"
