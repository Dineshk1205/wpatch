# Windows patching on VMware vSphere with Ansible Automation Platform

Patches Windows Server VMs on vSphere from `.msu` files on your own web server, one VM at a time:

pre-check (WinRM login, C: and datastore below 80%, services) → snapshot without memory →
install (already-installed patches are skipped) → reboot if needed → validate → evidence with the
change number.

Nothing is hard-coded:

| What | Comes from |
| --- | --- |
| Which VMs | vCenter: any VM with the tag `windows-sit`, `windows-uat` or `windows-prod` (category `patch-group`) |
| VM address | VMware Tools (the IP vCenter shows) |
| Patch files | `SHA256SUMS.txt` in the patch folder, read on every run |
| Patch folder URL | AAP job template variable `win_patch_base_url` |
| Passwords | AAP credentials (vCenter, Windows) |

## Files

```text
ansible.cfg
execution-environment/            image AAP runs the jobs in
  execution-environment.yml
  requirements.yml
inventory/vmware.vms.yml          VMs from vCenter, grouped by tag
playbooks/
  vmware_tag_setup.yml            once: creates the tag category and the 3 tags
  onboard_server.yml              puts a VM in SIT, UAT or PROD (sets its tag)
  windows_patch.yml               pre-check, snapshot, install, reboot, validate, evidence
  snapshot_cleanup.yml            deletes pre-patch snapshots older than 3 days
  snapshot_rollback.yml           reverts one VM to its pre-patch snapshot
  group_vars/                     settings: all, windows (WinRM), windows_sit/uat/prod
roles/
  windows_patching/               the work inside Windows
  vsphere_snapshot/               datastore check, snapshot, cleanup, revert in vCenter
http-server/                      SHA256SUMS.txt script for the patch folder
windows/enable-winrm.ps1          only if a VM's WinRM is not reachable
```

## Job templates in AAP

| Job template | Playbook | Credentials | Variables / survey |
| --- | --- | --- | --- |
| VMware tag setup | `playbooks/vmware_tag_setup.yml` | vCenter | run once |
| Onboard server | `playbooks/onboard_server.yml` | vCenter | survey: `onboard_action`, `onboard_vm_name`, `onboard_group` |
| Pre-check | `playbooks/windows_patch.yml` | Windows admin, vCenter | `patch_mode: precheck`; Limit on launch |
| Patch | `playbooks/windows_patch.yml` | Windows admin, vCenter | `patch_mode: patch`, `win_patch_base_url`; Limit on launch; survey: `change_number`, `win_patch_select`, `win_allow_reboot`, `patch_serial` |
| Snapshot cleanup | `playbooks/snapshot_cleanup.yml` | vCenter | schedule every 4 hours |
| Rollback | `playbooks/snapshot_rollback.yml` | Windows admin, vCenter | survey: `rollback_target`, `rollback_snapshot_name`, `rollback_confirm` |

## Main settings

| Variable | Default | Meaning |
| --- | --- | --- |
| `win_patch_select` | (survey) | `ALL`, or KB numbers / file names, comma separated |
| `change_number` | (survey) | Required to patch, 3–40 characters |
| `patch_serial` | `1` | VMs at a time; a failed VM stops the rest |
| `win_allow_reboot` | `true` | `false` = install only, report the pending reboot |
| `win_c_max_used_percent` | `80` | Fail if C: is fuller |
| `vmware_datastore_max_used_percent` | `80` | Fail if a VM datastore is fuller |
| `storage_check_override` | `false` | `true` = the two 80% checks only warn |
| `win_min_free_gb` | `15` (PROD `20`) | Free GB the install needs on C: (always enforced) |
| `snapshot_retention_days` | `3` | Days a pre-patch snapshot is kept |
| `vmware_validate_certs` | `false` | `true` when vCenter has a trusted certificate (also `validate_certs` in the inventory file) |

## Evidence

Each patched VM gets a **PATCH EVIDENCE** block in the job output, a JSON file in
`C:\ProgramData\AAP\patch-evidence\`, an Application event log entry (source `AAP-Patching`), and a
vCenter snapshot whose description starts with the change number.
