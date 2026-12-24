param([string[]]$Tests=@('tb_stream_axi_ring','tb_stream_axi_ring_capacity','tb_stream_ingress','tb_stream_rx','tb_stream_halfband','tb_stream_halfband_reference','tb_stream_aux','tb_stream_rate_chain','tb_stream_loopback','tb_stream_control','tb_stream_endpoint','tb_stream_cdc','tb_stream_fabric','tb_stream_mac256','tb_stream_bist','tb_stream_iq_pair','tb_stream_packet_mux','tb_stream_control_drop'))
$ErrorActionPreference = 'Stop'
[Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal'
$root = Split-Path -Parent $PSScriptRoot
$tools = 'D:\AMDDesignTools\2025.2\Vivado\bin'
$env:PROCESSOR_ARCHITECTURE = 'AMD64'
$env:NoDefaultCurrentDirectoryInExePath = $null
New-Item -ItemType Directory -Force -Path "$root\build\xsim" | Out-Null
Push-Location "$root\build\xsim"
try {
    $sources = @(Get-ChildItem -LiteralPath "$root\rtl" -Filter '*.sv' -File | Where-Object Name -NotIn @('ddr_bandwidth_top.sv','stream_top.sv') | ForEach-Object FullName)
    $sources += @(Get-ChildItem -LiteralPath "$root\sim" -Filter 'tb_*.sv' -File | ForEach-Object FullName)
    $sources += "$root\rtl\eth\awg_eth_bridge.sv"
    $sources += "$root\rtl\eth\vendor\verilog-ethernet\lib\axis\rtl\axis_async_fifo.v"
    $sources += 'D:\AMDDesignTools\2025.2\Vivado\data\verilog\src\glbl.v'
    & "$tools\xvlog.bat" --sv @sources *> "$root\reports\xvlog.log"
    if ($LASTEXITCODE -ne 0) { throw 'xvlog failed' }
    foreach ($test in $Tests) {
        & "$tools\xelab.bat" $test glbl -L xpm -L unisims_ver -mt 4 -s $test --debug typical *> "$root\reports\${test}_elaborate.log"
        if ($LASTEXITCODE -ne 0) { throw "xelab failed for $test" }
        & "$tools\xsim.bat" $test -runall -log "$root\reports\${test}_xsim.log" *> "$root\reports\${test}_console.log"
        $result = Get-Content -LiteralPath "$root\reports\${test}_xsim.log" -Raw
        if ($LASTEXITCODE -ne 0 -or $result -match 'Fatal:|Error:|FAIL' -or $result -notmatch 'TEST_PASS') { throw "xsim failed for $test" }
        Write-Output "$test PASS"
    }
} finally { Pop-Location }
