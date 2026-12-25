param([string[]]$Tests=@(), [string]$LogRoot='')
$ErrorActionPreference = 'Stop'
$options = @()
if ($LogRoot) { $options += @('--log-root', $LogRoot) }
& python "$PSScriptRoot\run_rtl_tests.py" @options @Tests
if ($LASTEXITCODE -ne 0) { throw 'RTL tests failed' }
