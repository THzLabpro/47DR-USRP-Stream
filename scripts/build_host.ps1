param(
    [string]$ToolRoot = $env:AMD_TOOLS_ROOT,
    [string]$CompilerDir = $env:MINGW_BIN
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Resolve-MinGwBin {
    param([string]$ExplicitDir, [string]$ExplicitToolRoot)
    $candidates = [System.Collections.Generic.List[string]]::new()
    if ($ExplicitDir) { $candidates.Add($ExplicitDir) }
    if ($ExplicitToolRoot) {
        $candidates.Add((Join-Path $ExplicitToolRoot 'Vitis\tps\mingw\10.0.0\win64.o\nt\bin'))
    }
    if ($env:XILINX_VITIS) {
        $candidates.Add((Join-Path $env:XILINX_VITIS 'tps\mingw\10.0.0\win64.o\nt\bin'))
    }
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        if (-not $drive.Root) { continue }
        $candidates.Add((Join-Path $drive.Root 'AMDDesignTools\2025.2\Vitis\tps\mingw\10.0.0\win64.o\nt\bin'))
        $candidates.Add((Join-Path $drive.Root 'Xilinx\2025.2\Vitis\tps\mingw\10.0.0\win64.o\nt\bin'))
        $candidates.Add((Join-Path $drive.Root 'Xilinx\Vitis\2025.2\tps\mingw\10.0.0\win64.o\nt\bin'))
    }
    $gxxCmd = Get-Command 'g++.exe' -ErrorAction SilentlyContinue
    if ($gxxCmd -and $gxxCmd.Source) {
        $candidates.Add((Split-Path -Parent $gxxCmd.Source))
    }
    foreach ($dir in $candidates) {
        if ($dir -and (Test-Path -LiteralPath (Join-Path $dir 'g++.exe'))) {
            return (Resolve-Path -LiteralPath $dir).Path
        }
    }
    throw 'MinGW-w64 g++.exe not found. Set AMD_TOOLS_ROOT (e.g. <path>\2025.2) or MINGW_BIN.'
}

$compilerDirectory = Resolve-MinGwBin -ExplicitDir $CompilerDir -ExplicitToolRoot $ToolRoot
$env:PATH = "$compilerDirectory;$env:PATH"
$compiler = Join-Path $compilerDirectory 'g++.exe'
New-Item -ItemType Directory -Force -Path "$root\build\host" | Out-Null
$winpthread = Join-Path $compilerDirectory 'libwinpthread-1.dll'
if (Test-Path -LiteralPath $winpthread) {
    Copy-Item -LiteralPath $winpthread -Destination "$root\build\host\libwinpthread-1.dll" -Force
}
& $compiler -std=c++17 -O2 -Wall -Wextra -Wpedantic -shared -static-libgcc -static-libstdc++ -I "$root\host\include" "$root\host\src\usrp47dr_stream.cpp" -o "$root\build\host\usrp47dr_stream.dll" "-Wl,--out-implib,$root\build\host\libusrp47dr_stream.a" -lws2_32 -lwinmm
if ($LASTEXITCODE -ne 0) { throw 'Host DLL compilation failed' }
& $compiler -std=c++17 -O2 -Wall -Wextra -Wpedantic -static-libgcc -static-libstdc++ -I "$root\host\include" "$root\host\src\stream_bench.cpp" -L "$root\build\host" -lusrp47dr_stream -lwinmm -o "$root\build\host\stream_bench.exe"
if ($LASTEXITCODE -ne 0) { throw 'Benchmark compilation failed' }
& $compiler -std=c++17 -O2 -Wall -Wextra -Wpedantic -static-libgcc -static-libstdc++ -I "$root\host\include" "$root\host\tests\test_native.cpp" -L "$root\build\host" -lusrp47dr_stream -lws2_32 -lwinmm -o "$root\build\host\test_native.exe"
if ($LASTEXITCODE -ne 0) { throw 'Native test compilation failed' }
Write-Output 'HOST_BUILD_PASS'
