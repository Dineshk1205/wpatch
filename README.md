# Windows Patching on VMware vSphere with Red Hat Ansible Automation Platform

Patch Windows Server VMs on VMware vSphere from **Red Hat Ansible Automation Platform (AAP)**:
servers are picked by **vCenter tags**, checked first, snapshotted, patched from your own web
server with **.msu / .cab / .msi** files, rebooted, validated, and recorded against a **change number**.

> **Full step-by-step guide with screenshots:**
> **https://kdinesh.in/windows-patching-ansible/**
>
> This README explains the repository: what each file does, what you must change for your
> environment, and the order to set things up. For every click in the AAP web UI, follow the blog.

There are many ways to patch Windows (WSUS, Configuration Manager, HCL BigFix and others).
This repository shows one way to do it with Ansible, which is useful when AAP already runs the
rest of your automation.

---

## Contents

- [What it does](#what-it-does)
- [How a run works](#how-a-run-works)
- [Tested with](#tested-with)
- [Repository layout](#repository-layout)
- [What you must change for your environment](#what-you-must-change-for-your-environment)
- [Setup order (summary)](#setup-order-summary)
- [Running it](#running-it)
- [Variables you can change](#variables-you-can-change)
- [Supported patch files](#supported-patch-files)
- [Evidence](#evidence)
- [Snapshots: cleanup and rollback](#snapshots-cleanup-and-rollback)
- [Before production](#before-production)
- [Good to know](#good-to-know)

---

## What it does

| Feature | How |
| --- | --- |
| Dynamic servers | VMs with the vCenter tag `windows-sit`, `windows-uat` or `windows-prod` (category `patch-group`) are added to the groups `windows_sit`, `windows_uat`, `windows_prod`. Remove the tag and the VM leaves. No host names or IPs in the code. |
| Pre-check | Datastore(s) of the VM and C: must be **80% used or less**, at least **15 GB free** on C: (20 GB for PROD), WinRM reachable, WinRM and VMware Tools running, no unexplained pending reboot. |
| Snapshot | Disks only: **no memory, no quiesce**. One snapshot per change number per VM (`aap-prepatch-<change>-<UTC time>`); a retry of the same change reuses it. Deleted after **3 days**. |
| Install | `.msu` / `.cab` with **DISM**, `.msi` with **msiexec** (silent, all users). Install **ALL** files in the folder or only the KB numbers / file names you choose. Updates first, oldest KB first. |
| Reboot | Only when Windows needs it (a second reboot if Windows still asks). |
| Validate | Connection, boot time changed after a reboot, required services running, and every Automatic service that ran before is running again. |
| Evidence | Change number, build before/after, installed files, snapshot, in the job output, a JSON file on each server and the Windows event log. |
| Batches | One server at a time by default (`patch_serial`). A failed server stops the next batches and keeps its snapshot for rollback. |
| Cleanup | Downloaded patch files are deleted from each server after the run, on success or failure. |
| PROD guard | PROD servers are refused unless `allow_prod: true` is passed (by a PROD workflow with an approval step). |

## How a run works

```
AAP workflow "Windows Patching | vSphere"
  1. Inventory sync from vCenter        (tags -> groups)
  2. Pre-check job   (patch_mode: precheck)
        fail -> Approval "Pre-check failed - continue?" -> Patch with storage_check_override: true
  3. Patch job       (patch_mode: patch), per batch of servers:
        pre-check -> download files -> snapshot -> install in order -> reboot if needed
        -> validate -> evidence -> delete downloaded files
  4. Summary table for all servers
Scheduled job: delete pre-patch snapshots older than 3 days
```

## Tested with

| Component | Version / value |
| --- | --- |
| Red Hat Ansible Automation Platform | 2.6, running on Red Hat OpenShift |
| Execution environment base | `registry.redhat.io/ansible-automation-platform/ee-minimal-rhel9:2.18` (ansible-core 2.18) |
| Collections | `ansible.windows` >= 2.6.0, `vmware.vmware` >= 2.9.0 |
| VMware | vCenter Server (REST API `/api`), Windows VMs with VMware Tools |
| Windows | Windows Server 2025 Standard |
| Patches | KB5043080 (checkpoint) + KB5143580 (build 26100.34034), 7-Zip MSI, PuTTY MSI |
| Connection | WinRM over HTTP 5985 with NTLM (HTTPS 5986 recommended for production) |

## Repository layout

```
.
├── ansible.cfg                         Ansible settings (inventory file, roles path, plugins)
├── execution-environment/
│   ├── execution-environment.yml       EE build file for ansible-builder
│   └── requirements.yml                Collections in the EE
├── inventory/
│   └── vmware.vms.yml                  Dynamic vCenter inventory: tags -> groups
├── playbooks/
│   ├── windows_patch.yml               Pre-check and patch (the main playbook)
│   ├── vmware_tag_setup.yml            Creates the tag category and tags (run once)
│   ├── snapshot_cleanup.yml            Deletes pre-patch snapshots older than 3 days
│   ├── snapshot_rollback.yml           Reverts one VM to its pre-patch snapshot
│   └── group_vars/
│       ├── all.yml                     Limits shared by all servers (80%, retention, certificates)
│       ├── windows.yml                 WinRM connection settings and required services
│       ├── windows_sit.yml             SIT settings (patch_env: SIT)
│       ├── windows_uat.yml             UAT settings (patch_env: UAT)
│       └── windows_prod.yml            PROD settings (stricter)
├── roles/
│   ├── windows_patching/               Windows side: catalog, pre-check, download, install, validate, evidence
│   │   ├── defaults/main.yml           All Windows settings with their default values
│   │   ├── files/host_state.ps1        Reads the server state (build, C:, reboot pending, services)
│   │   └── tasks/*.yml
│   └── vsphere_snapshot/               vCenter side: datastore check, snapshot create, cleanup, revert
│       ├── defaults/main.yml
│       └── tasks/*.yml
├── http-server/README.md               How to set up the patch folder
└── windows/enable-winrm.ps1            Prepares a Windows VM for WinRM
```

| Playbook / task file | Runs on | Purpose |
| --- | --- | --- |
| `playbooks/windows_patch.yml` | Windows VMs + AAP execution environment | Pre-check, snapshot, install, reboot, validate, evidence, summary |
| `roles/windows_patching/tasks/catalog.yml` | Execution environment (once) | Reads the patch folder listing and builds the install list |
| `roles/windows_patching/tasks/precheck.yml` | Windows VM | Group, PROD guard, datastore, C:, services, pending reboot, download |
| `roles/windows_patching/tasks/download.yml` | Windows VM | Downloads the selected files to `C:\AAP\patches` |
| `roles/windows_patching/tasks/install.yml` / `install_one.yml` | Windows VM | Installs each file in order with DISM or msiexec, reboots |
| `roles/windows_patching/tasks/validate.yml` | Windows VM | Post-patch checks |
| `roles/windows_patching/tasks/evidence.yml` | Windows VM | JSON evidence file and event log entry |
| `roles/vsphere_snapshot/tasks/datastore_check.yml` | Execution environment -> vCenter | Datastore usage through the vCenter REST API |
| `roles/vsphere_snapshot/tasks/create.yml` | Execution environment -> vCenter | Disk-only snapshot, reuse per change |
| `roles/vsphere_snapshot/tasks/cleanup.yml` | Execution environment -> vCenter | Deletes this automation's snapshots after the retention |
| `roles/vsphere_snapshot/tasks/revert.yml` | Execution environment -> vCenter | Reverts and powers on the VM |

## What you must change for your environment

Nothing in the code holds your server names, IPs or passwords. These are the places to set
your own values:

| What | Where | My lab value | Change to |
| --- | --- | --- | --- |
| Git repository | AAP project | `https://github.com/Dineshk1205/wpatch.git` | Your fork / internal Git URL |
| EE image name | `ansible-builder build -t ...`, AAP Execution Environment | `quay.io/dineshreddy/windows-patching-vsphere-ee:1.0.0` | Your registry and namespace |
| vCenter address, user, password | AAP credential, type **VMware vCenter** | `172.16.16.17`, `administrator@vsphere.local` | Your vCenter and a **service account** |
| Windows user, password | AAP credential, type **Machine** | `Administrator` | A **domain service account** |
| Patch server URL | Patch job template extra variable `win_patch_base_url` | `http://172.16.16.101/patch/` | Your web server folder |
| Which servers | vCenter tags `windows-sit/uat/prod` on the VMs | wtest1, wtest2 tagged `windows-uat` | Tag your VMs |
| WinRM source network | `windows/enable-winrm.ps1 -AapNetwork` | `172.16.16.0/24` | Your AAP / OpenShift node subnet |
| vCenter certificate check | `inventory/vmware.vms.yml` (`validate_certs`) and `playbooks/group_vars/all.yml` (`vmware_validate_certs`) | `false` (self-signed lab) | `true` with a trusted certificate |
| Search scope in vCenter (optional) | `inventory/vmware.vms.yml` (`search_paths`) | not set | Your Windows VM folders |
| Storage limits | `playbooks/group_vars/all.yml` | 80% datastore, 80% C: | Your policy |
| Free space on C: | `roles/windows_patching/defaults/main.yml` (`win_min_free_gb`), PROD in `windows_prod.yml` | 15 GB, PROD 20 GB | Your policy |
| Snapshot retention | `playbooks/group_vars/all.yml` (`snapshot_retention_days`) | 3 days | Your policy |
| Snapshot quiesce | `playbooks/group_vars/all.yml` (`vmware_snapshot_quiesce`) | `false` | `true` for VSS-consistent snapshots |
| WinRM over HTTPS | `playbooks/group_vars/windows.yml` (commented example) | HTTP 5985 + NTLM | HTTPS 5986 |
| Services that may stop on their own | `roles/windows_patching/defaults/main.yml` (`win_service_baseline_exclude`) | default list | Add services your servers start on demand |
| App health checks (optional) | `win_health_urls`, `win_health_ports` in `windows_sit/uat/prod.yml` | empty | Your URLs / ports |

If you keep the tag names (`windows-sit`, `windows-uat`, `windows-prod`) you do not need to edit
`inventory/vmware.vms.yml`. If you rename them, change them in `inventory/vmware.vms.yml`,
`playbooks/vmware_tag_setup.yml` and the group names in `playbooks/group_vars/`.

## Setup order (summary)

Each step has screenshots in the blog: **https://kdinesh.in/windows-patching-ansible/**

1. **Download** this repository and push it to your own Git server.
2. **Windows VMs:** run `windows/enable-winrm.ps1` as Administrator; VMware Tools must be running.
   Test from a Linux host: `curl -s -o /dev/null -w '%{http_code}' http://<vm-ip>:5985/wsman` returns `405`.
3. **Patch server:** web server folder with directory listing on; copy `.msu` / `.cab` / `.msi` files
   (see `http-server/README.md`).
4. **Execution environment:**
   ```bash
   pip3 install ansible-builder
   podman login registry.redhat.io
   cd execution-environment
   ansible-builder build -t <registry>/<namespace>/windows-patching-vsphere-ee:1.0.0 -f execution-environment.yml
   podman push <registry>/<namespace>/windows-patching-vsphere-ee:1.0.0
   ```
5. **AAP credentials:** `vsphere` (VMware vCenter) and `Windows admin` (Machine).
6. **AAP execution environment:** add the image.
7. **AAP project:** this repository, branch `main`, *Update revision on launch*.
8. **AAP inventory** `Windows vSphere VMs` with source *Sourced from a Project*, file
   `inventory/vmware.vms.yml`, credential `vsphere`, *Overwrite*, *Overwrite variables*,
   *Update on launch*; schedule the sync every 15 minutes.
9. **Tags:** job template with `playbooks/vmware_tag_setup.yml` (credential `vsphere`), run once,
   then tag the VMs in vCenter and sync the inventory.
10. **Job template `Windows vSphere | Pre-check`:** `playbooks/windows_patch.yml`, credentials
    `Windows admin` + `vsphere`, extra variables `patch_mode: precheck`, *Prompt on launch* for extra variables.
11. **Job template `Windows vSphere | Patch`:** same playbook and credentials, extra variables
    `patch_mode: patch` and `win_patch_base_url: http://<server>/<folder>/`, *Prompt on launch* for extra variables.
12. **Workflow `Windows Patching | vSphere`:** inventory sync -> Pre-check -> (success) Patch;
    Pre-check -> (fail) Approval -> (success) Patch with `storage_check_override: true`.
    Survey: `change_number`, `patch_target`, `win_patch_select`, `win_allow_reboot`, `patch_serial`.
13. **Job template `Windows vSphere | Snapshot cleanup`:** `playbooks/snapshot_cleanup.yml`,
    credential `vsphere`, scheduled every 4 hours.
14. **Job template `Windows vSphere | Rollback`:** `playbooks/snapshot_rollback.yml`,
    credentials `vsphere` + `Windows admin`, survey `rollback_target`, `rollback_snapshot_name`, `rollback_confirm`.

## Running it

Launch the workflow and answer the survey:

| Survey question | Variable | Example |
| --- | --- | --- |
| Change number | `change_number` | `CHG0012345` (3-40 letters, digits, `.`, `_`, `-`) |
| Server group | `patch_target` | `windows_uat` (also accepts a VM name or names separated by commas) |
| Patches to install | `win_patch_select` | `ALL`, or `KB5143580`, or `KB5143580, 7z2603-x64.msi` |
| Reboot if needed | `win_allow_reboot` | `true` |
| Servers at a time | `patch_serial` | `1` (or a number / percentage) |

The job ends with a status table like:

```
SERVER   GROUP  RESULT   OS BUILD                  REBOOT  INSTALLED
wtest2   UAT    SUCCESS  26100.1742 > 26100.34034  DONE    KB5043080,KB5143580
   -> evidence: C:\ProgramData\AAP\patch-evidence\CHG0001001_wtest2_....json | snapshot: aap-prepatch-CHG0001001-...
```

Running `ansible-playbook` outside AAP is possible but not the main use; you then need to give
the vCenter details as environment variables (`VMWARE_HOST`, `VMWARE_USER`, `VMWARE_PASSWORD`)
and the Windows user/password as `ansible_user` / `ansible_password`.

## Variables you can change

Pass them as AAP extra variables, or set them in `playbooks/group_vars/`.

| Variable | Default | Meaning |
| --- | --- | --- |
| `patch_mode` | `patch` | `precheck` = checks only; `patch` = full run |
| `patch_target` | `windows` | Group, VM name, or names separated by commas |
| `change_number` | (required to patch) | Shown in evidence and the snapshot description |
| `win_patch_base_url` | (required to patch) | Patch folder URL, e.g. `http://10.0.0.50/patch/` |
| `win_patch_select` | `""` | `ALL`, KB numbers or file names |
| `patch_serial` | `1` | Servers per batch |
| `win_allow_reboot` | `true` | `false` = install only, reboot later |
| `win_reboot_between_patches` | `false` | Reboot after each file that asks for it |
| `storage_check_override` | `false` | `true` = 80% storage limits only warn (set by the approval branch) |
| `allow_prod` | `false` | Must be `true` to patch PROD |
| `win_install_timeout` | `7200` | Seconds one file may take to install |
| `win_cleanup_patch_files` | `true` | Delete downloaded files after the run |
| `snapshot_retention_days` | `3` | Days to keep pre-patch snapshots |
| `vmware_datastore_max_used_percent` | `80` | Datastore limit |
| `win_c_max_used_percent` | `80` | C: limit |
| `win_min_free_gb` | `15` (PROD `20`) | Minimum free space on C: |

## Supported patch files

| Type | Installed with | Order | Result codes |
| --- | --- | --- | --- |
| `.msu`, `.cab` | `DISM /Online /Add-Package /PackagePath:<file> /Quiet /NoRestart` | By KB number in the file name, oldest first | `0` installed, `3010` reboot needed, `0x800F081E` not applicable (reported, not a failure) |
| `.msi` | `msiexec /i <file> ALLUSERS=1 /qn /norestart /l*v <log>` | After the updates, by file name | `0` installed, `3010`/`1641` reboot needed, `1638` already installed (reported, not a failure) |

Any other exit code fails the server. Other file types (`.exe`, `.txt`) in the folder are ignored.
For Windows Server 2025 cumulative updates, copy the checkpoint update too (for example KB5043080);
it is installed first because of its lower KB number.

## Evidence

| Place | What |
| --- | --- |
| AAP job output | `PATCH EVIDENCE` block per server and the status table |
| AAP job Details tab | `windows_patch_report` (set_stats) |
| Each server | `C:\ProgramData\AAP\patch-evidence\<change>_<server>_<time>.json`, MSI logs in `install-logs\` |
| Windows event log | Application, source `AAP-Patching`, event ID 1000 |
| vCenter | Snapshot `aap-prepatch-<change>-<time>`, change number in the description |

## Snapshots: cleanup and rollback

- **Cleanup:** each patch run deletes the VM's expired snapshots before taking a new one, and
  `playbooks/snapshot_cleanup.yml` (scheduled) deletes the rest. Only names starting with
  `aap-prepatch-` are touched; snapshots made by people are never deleted.
- **Rollback:** `playbooks/snapshot_rollback.yml` with `rollback_target=<vm name>`,
  `rollback_confirm=yes` and optionally `rollback_snapshot_name`. Everything written to the VM's
  disks after the snapshot is lost.

## Before production

- **Service accounts:** a vCenter account with a custom role on the Windows VM folders only
  (snapshots create/remove/revert, power on, read inventory and tags, assign tags, browse datastores)
  and a domain Windows account in the local Administrators group of the patch servers (Group Policy).
  Keep passwords only in AAP credentials or fetch them from a vault with a credential lookup.
- **WinRM:** Windows Firewall on; port 5985/5986 only from the AAP node subnet; prefer HTTPS or Kerberos.
- **Certificates:** set `validate_certs: true` (inventory) and `vmware_validate_certs: true`;
  serve patch files over HTTPS and keep `win_patch_validate_certs: true`.
- **Code and images:** private Git repository with reviews; EE in a private registry.
- **PROD:** a separate workflow with an approval step before the patch step and `allow_prod: true`;
  only approvers can approve. Patch SIT, then UAT, then PROD.
- **Schedules:** inventory sync and snapshot cleanup; check they keep running.

## Good to know

- A Windows Server 2025 cumulative update can take 30-60 minutes per server plus the reboot.
  Use `patch_serial` to patch several servers in parallel.
- Per-user services (names like `CDPUserSvc_1a2b3c`) are ignored by the service check automatically.
  If a "Services running before but not now" message names a service that starts on demand
  (for example `AppXSvc`), add it to `win_service_baseline_exclude`.
- The pre-check does not download files; files are downloaded only in a patch run and deleted afterwards.

---

**Author:** DineshReddy Kayithi · Blog: https://kdinesh.in · Guide: https://kdinesh.in/windows-patching-ansible/
