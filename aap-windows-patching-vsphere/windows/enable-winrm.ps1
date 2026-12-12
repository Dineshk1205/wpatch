# Prepare a Windows Server VM on vSphere for Ansible over WinRM (the default in this repo).
# WinRM is already on in Windows Server; this makes sure the service, the http listener and the
# firewall rule are in place, and lets the AAP network reach port 5985.
# Run once as Administrator on each VM (or bake into your template).
#
# Set $AapNetwork to the address range AAP connects from (your OpenShift worker nodes' subnet),
# or leave 'Any'.
param(
    [string]$AapNetwork = 'Any'      # for example '172.16.10.0/24'
)
$ErrorActionPreference = 'Stop'

# 1. WinRM service on and automatic; http listener on 5985
Set-Service -Name WinRM -StartupType Automatic
Start-Service -Name WinRM
if (-not (Get-ChildItem WSMan:\localhost\Listener | Where-Object { $_.Keys -contains 'Transport=HTTP' })) {
    winrm quickconfig -quiet | Out-Null
}

# 2. Firewall: allow WinRM http from the AAP network on every profile
#    (on the Public profile Windows allows only the local subnet by default)
$rule = Get-NetFirewallRule -Name 'WINRM-HTTP-In-TCP' -ErrorAction SilentlyContinue
if ($rule) {
    Set-NetFirewallRule -Name 'WINRM-HTTP-In-TCP' -Enabled True -Profile Any -RemoteAddress $AapNetwork
} else {
    New-NetFirewallRule -Name 'WINRM-HTTP-In-TCP' -DisplayName 'Windows Remote Management (HTTP-In)' `
        -Enabled True -Direction Inbound -Protocol TCP -LocalPort 5985 -Action Allow -Profile Any -RemoteAddress $AapNetwork
}
Get-NetFirewallRule -Name 'WINRM-HTTP-In-TCP-PUBLIC' -ErrorAction SilentlyContinue |
    Set-NetFirewallRule -RemoteAddress $AapNetwork

# 3. Show the result
winrm enumerate winrm/config/listener
Get-Service WinRM, VMTools | Format-Table Name, Status, StartType
Write-Host "WinRM ready on port 5985. Test from the jumpbox: curl -s -o /dev/null -w '%{http_code}' http://<this-vm-ip>:5985/wsman  (405 = reachable)"
