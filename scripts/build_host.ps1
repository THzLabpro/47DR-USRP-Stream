$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$compilerDirectory = 'D:\AMDDesignTools\2025.2\Vitis\tps\mingw\10.0.0\win64.o\nt\bin'
$env:PATH = "$compilerDirectory;$env:PATH"
$compiler = Join-Path $compilerDirectory 'g++.exe'
New-Item -ItemType Directory -Force -Path "$root\build\host" | Out-Null
Copy-Item -LiteralPath (Join-Path $compilerDirectory 'libwinpthread-1.dll') -Destination "$root\build\host\libwinpthread-1.dll" -Force
& $compiler -std=c++17 -O2 -Wall -Wextra -Wpedantic -shared -static-libgcc -static-libstdc++ -I "$root\host\include" "$root\host\src\usrp47dr_stream.cpp" -o "$root\build\host\usrp47dr_stream.dll" "-Wl,--out-implib,$root\build\host\libusrp47dr_stream.a" -lws2_32 -lwinmm
if ($LASTEXITCODE -ne 0) { throw 'Host DLL compilation failed' }
& $compiler -std=c++17 -O2 -Wall -Wextra -Wpedantic -static-libgcc -static-libstdc++ -I "$root\host\include" "$root\host\src\stream_bench.cpp" -L "$root\build\host" -lusrp47dr_stream -lwinmm -o "$root\build\host\stream_bench.exe"
if ($LASTEXITCODE -ne 0) { throw 'Benchmark compilation failed' }
& $compiler -std=c++17 -O2 -Wall -Wextra -Wpedantic -static-libgcc -static-libstdc++ -I "$root\host\include" "$root\host\tests\test_native.cpp" -L "$root\build\host" -lusrp47dr_stream -lws2_32 -lwinmm -o "$root\build\host\test_native.exe"
if ($LASTEXITCODE -ne 0) { throw 'Native test compilation failed' }
Write-Output 'HOST_BUILD_PASS'
