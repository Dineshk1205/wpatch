# Returns one object describing the server. Used before and after patching
# so the two states can be compared. Read-only: makes no changes.
param(
    [string[]]$RequiredServices = @()
)

$ErrorActionPreference = 'Stop'
$Ansible.Changed = $false

$os   = Get-CimInstance -ClassName Win32_OperatingSystem
$cv   = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'"

# Reboot-pending flags used by Windows servicing and Windows Update.
$cbsPending = Test-Path -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
$wuPending  = Test-Path -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
$fileRename = $null -ne (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' `
                          -Name PendingFileRenameOperations -ErrorAction SilentlyContinue)

$services = @{}
foreach ($name in $RequiredServices) {
    $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
    $services[$name] = if ($svc) { $svc.Status.ToString() } else { 'Missing' }
}

[pscustomobject]@{
    computer_name         = $env:COMPUTERNAME
    caption               = $os.Caption
    build                 = '{0}.{1}' -f $cv.CurrentBuild, $cv.UBR
    last_boot_utc         = $os.LastBootUpTime.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss')
    c_free_gb             = [math]::Round($disk.FreeSpace / 1GB, 2)
    c_size_gb             = [math]::Round($disk.Size / 1GB, 2)
    c_used_percent        = [math]::Round((($disk.Size - $disk.FreeSpace) * 100.0) / $disk.Size, 1)
    reboot_pending        = ($cbsPending -or $wuPending)
    reboot_pending_cbs    = $cbsPending
    reboot_pending_wu     = $wuPending
    file_rename_pending   = $fileRename
    hotfixes              = @(Get-HotFix | Select-Object -ExpandProperty HotFixID)
    # Per-user services (e.g. CDPUserSvc_1a2b3c) run only while someone is logged on and get a new
    # name after every logon, so they are left out (service Type flag 0x40 / 0x80 in the registry).
    running_auto_services = @(Get-CimInstance -ClassName Win32_Service -Filter "StartMode='Auto' AND State='Running'" |
                              Where-Object {
                                  $type = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($_.Name)" -Name Type -ErrorAction SilentlyContinue).Type
                                  -not ([int]$type -band 0xC0)
                              } |
                              Select-Object -ExpandProperty Name)
    required_services     = $services
}
