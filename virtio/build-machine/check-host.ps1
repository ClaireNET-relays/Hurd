# check-host.ps1 - report what this Windows PC offers for the Hurd virtio build.
# Run in PowerShell (no admin needed):  powershell -ExecutionPolicy Bypass -File check-host.ps1
$os  = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$cs  = Get-CimInstance Win32_ComputerSystem
"OS:        $($os.Caption) build $($os.BuildNumber)"
"CPU:       $($cpu.Name) ($($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads)"
"RAM:       {0:N1} GB total, {1:N1} GB free" -f ($cs.TotalPhysicalMemory/1GB), ($os.FreePhysicalMemory*1KB/1GB)
"VT in firmware: $($cpu.VirtualizationFirmwareEnabled)   Hypervisor running: $($cs.HypervisorPresent)"
Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Used -ne $null } |
  ForEach-Object { "Drive {0}: {1:N0} GB free of {2:N0} GB" -f $_.Name, ($_.Free/1GB), (($_.Used+$_.Free)/1GB) }
"--- WSL ---"
try { wsl.exe --version 2>$null; wsl.exe -l -v 2>$null } catch { "WSL not installed" }
if (Test-Path "$env:USERPROFILE\.wslconfig") { "--- .wslconfig ---"; Get-Content "$env:USERPROFILE\.wslconfig" }
"--- VMware ---"
$vmw = Get-ChildItem 'HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.' -ErrorAction SilentlyContinue
if ($vmw) { $vmw | ForEach-Object { $_.PSChildName } } else { "VMware not found" }
