param([string]$Xsa='', [string]$ToolRoot=$env:AMD_TOOLS_ROOT, [switch]$ReuseBsp)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if(!$Xsa){$Xsa=Join-Path $root 'build\system\rf_usrp_stream_v1.xsa'}
$Xsa=(Resolve-Path -LiteralPath $Xsa).Path

function Resolve-AmdToolRoot {
    param([string]$ExplicitRoot)
    $candidates = [System.Collections.Generic.List[string]]::new()
    if ($ExplicitRoot) { $candidates.Add($ExplicitRoot) }
    if ($env:XILINX_VITIS) { $candidates.Add((Split-Path -Parent $env:XILINX_VITIS)) }
    $vitisCmd = Get-Command 'vitis.bat' -ErrorAction SilentlyContinue
    if ($vitisCmd -and $vitisCmd.Source) {
        $candidates.Add((Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $vitisCmd.Source))))
    }
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        if (-not $drive.Root) { continue }
        $candidates.Add((Join-Path $drive.Root 'AMDDesignTools\2025.2'))
        $candidates.Add((Join-Path $drive.Root 'Xilinx\2025.2'))
    }
    foreach ($dir in $candidates) {
        if ($dir -and (Test-Path -LiteralPath (Join-Path $dir 'Vitis\bin\vitis.bat'))) {
            return (Resolve-Path -LiteralPath $dir).Path
        }
    }
    throw 'Vitis 2025.2 not found. Pass -ToolRoot or set AMD_TOOLS_ROOT to your 2025.2 installation directory.'
}

$tool=Resolve-AmdToolRoot -ExplicitRoot $ToolRoot
$out=Join-Path $root 'build\firmware'
$bsp=Join-Path $out 'bsp'
$workspace=Join-Path $bsp 'ws'
New-Item -ItemType Directory -Force -Path $out,$workspace | Out-Null
$previousTemp=$env:TEMP;$previousTmp=$env:TMP
$taskTemp=Join-Path $previousTemp ('usrp47dr-vitis-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $taskTemp | Out-Null
$env:TEMP=$taskTemp;$env:TMP=$taskTemp
Set-Content -LiteralPath (Join-Path $out 'temporary_directory.txt') -Value $taskTemp -Encoding UTF8
try {
$hash=(Get-FileHash -LiteralPath $Xsa -Algorithm SHA256).Hash
$marker=Join-Path $bsp 'xsa.sha256'
if(!(Test-Path -LiteralPath $marker) -or (Get-Content -LiteralPath $marker -Raw).Trim() -ne $hash){
    if(Test-Path -LiteralPath (Join-Path $workspace 'awg')){
        $resolved=[IO.Path]::GetFullPath($workspace)
        if(!$resolved.StartsWith([IO.Path]::GetFullPath($out)+[IO.Path]::DirectorySeparatorChar)){throw 'BSP path leaves firmware output'}
        Move-Item -LiteralPath $workspace -Destination (Join-Path $bsp ('ws_previous_'+(Get-Date -Format 'yyyyMMdd_HHmmss')))
        New-Item -ItemType Directory -Path $workspace | Out-Null
    }
    @{workspace=$workspace;xsa=$Xsa}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $bsp 'request.json') -Encoding UTF8
    $env:AWG_FW_REQUEST=Join-Path $bsp 'request.json'
    $env:PYTHONDONTWRITEBYTECODE='1';$env:PROCESSOR_ARCHITECTURE='AMD64'
    & "$tool\Vitis\bin\vitis.bat" -s "$root\software\build\build_vitis_bsp.py" *> "$bsp\vitis.log"
    if(!(Test-Path -LiteralPath "$workspace\bsp.ok")){throw "Vitis BSP failed. See $bsp\vitis.log"}
    Set-Content -LiteralPath $marker -Value $hash -Encoding ascii
}
$export=Join-Path $workspace 'awg\export\awg\sw\a53'
$gnu=Join-Path $tool 'gnu\aarch64\nt\aarch64-none\bin'
$cc=Join-Path $gnu 'aarch64-none-elf-gcc.exe'
$obj=Join-Path $out 'obj';New-Item -ItemType Directory -Force -Path $obj|Out-Null
$src=Join-Path $root 'software\src'
$flags=@('-Wall','-Wextra','-O2','-g3','-DSDT','-DXLNX_PLATFORM','-D__BAREMETAL__','-mcpu=cortex-a53',
    "-specs=$export\Xilinx.spec","-I$export\include","-I$src","-I$src\devices","-I$src\rfsoc")
$objects=@()
Set-Content -LiteralPath "$out\compile.log" -Value '' -Encoding utf8
foreach($file in Get-ChildItem -LiteralPath $src -Recurse -Filter '*.c'){
    $object=Join-Path $obj ($file.FullName.Substring($src.Length+1).Replace('\','_')+'.o')
    $ErrorActionPreference='Continue'
    & $cc @flags -c $file.FullName -o $object 2>&1|Out-File -LiteralPath "$out\compile.log" -Encoding utf8 -Append
    $compilerExit=$LASTEXITCODE
    $ErrorActionPreference='Stop'
    if($compilerExit -ne 0){throw "Firmware compile failed at $($file.Name)"};$objects+=$object
}
$elf=Join-Path $out 'rf_usrp_stream_init.elf'
$ErrorActionPreference='Continue'
& $cc '-mcpu=cortex-a53' "-specs=$export\Xilinx.spec" "-Wl,-T,$src\lscript.ld" "-L$export\lib" "-Wl,-Map=$out\firmware.map" -o $elf @objects '-Wl,--start-group' '-lxil' '-lxilstandalone' '-lxiltimer' '-lmetal' '-lm' '-lgcc' '-lc' '-Wl,--end-group' 2>&1|Out-File -LiteralPath "$out\compile.log" -Encoding utf8 -Append
$compilerExit=$LASTEXITCODE
$ErrorActionPreference='Stop'
if($compilerExit -ne 0){throw 'Firmware link failed'}
& "$gnu\aarch64-none-elf-size.exe" $elf|Set-Content -LiteralPath "$out\size.txt"
& "$gnu\aarch64-none-elf-nm.exe" -n $elf|Set-Content -LiteralPath "$out\symbols.txt"
"xsa_sha256=$hash`nelf_sha256=$((Get-FileHash -LiteralPath $elf -Algorithm SHA256).Hash)"|Set-Content -LiteralPath "$out\artifacts.txt"
Write-Output 'STREAM_VITIS_FIRMWARE_BUILD_PASS'
} finally {
    $env:TEMP=$previousTemp
    $env:TMP=$previousTmp
    try {
        $resolvedTaskTemp=[IO.Path]::GetFullPath($taskTemp)
        $resolvedPreviousTemp=[IO.Path]::GetFullPath($previousTemp)
        $previousPrefix=$resolvedPreviousTemp.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar)+[IO.Path]::DirectorySeparatorChar
        $taskItem=Get-Item -LiteralPath $resolvedTaskTemp -Force -ErrorAction SilentlyContinue
        $insidePreviousTemp=$resolvedTaskTemp.StartsWith($previousPrefix,[StringComparison]::OrdinalIgnoreCase)
        $isReparse=$false
        if($taskItem){
            $isReparse=(($taskItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) -or [bool]$taskItem.LinkType
            if(!$isReparse){
                $isReparse=@(Get-ChildItem -LiteralPath $resolvedTaskTemp -Force -Recurse -ErrorAction Stop |
                    Where-Object { (($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) -or [bool]$_.LinkType }).Count -gt 0
            }
        }
        if($taskItem -and $insidePreviousTemp -and !$isReparse){
            Remove-Item -LiteralPath $resolvedTaskTemp -Recurse -Force -ErrorAction Stop
        } elseif($taskItem){
            Write-Warning "保留未删除的临时目录，未通过路径或符号链接安全校验: $resolvedTaskTemp"
        }
    } catch {
        Write-Warning "删除本脚本临时目录失败: $taskTemp. $($_.Exception.Message)"
    }
}
