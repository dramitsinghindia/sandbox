# User Guide

Complete end-to-end guide for deploying and operating the CAPEv2 Air-Gap Build Kit.

---

## Table of Contents

1. [Overview](#overview)
2. [Architecture](#architecture)
3. [Prerequisites](#prerequisites)
4. [Quick Start](#quick-start)
5. [Detailed Staging (Online)](#detailed-staging-online)
6. [Detailed Deployment (Offline)](#detailed-deployment-offline)
7. [Guest VM Preparation](#guest-vm-preparation)
7. [Operations & Maintenance](#operations--maintenance)
8. [Threat Intelligence](#threat-intelligence)
9. [GUI & TUI](#gui--tui)
10. [Bundle Management](#bundle-management)
11. [Troubleshooting](#troubleshooting)
12. [Advanced Topics](#advanced-topics)

---

## Overview

The **CAPEv2 Air-Gap Build Kit** enables deployment of a fully-functional CAPEv2 malware analysis sandbox into **completely isolated (air-gapped) networks**.

### Key Concepts

| Concept | Description |
|---------|-------------|
| **Staging Host** | Internet-connected machine that builds the bundle (same OS as target) |
| **Target Host** | Air-gapped machine where CAPE runs |
| **Bundle** | Self-contained tarball with packages, overlays, wheels, guest tools, intel |
| **Drivers** | Modular components for distro, hypervisor, netsim, database |
| **Intel** | MISP IOCs, YARA rules, Sigma rules — synced online, deployed offline |

### Supported Platforms

| Category | Options |
|----------|---------|
| **Distro** | Ubuntu 22.04/24.04, Debian 12, Rocky 9, Alma 9, RHEL 9 |
| **Hypervisor** | KVM/libvirt, VMware ESXi (govc), VirtualBox |
| **Network Sim** | INetSim, FakeNet-NG, Drop (none) |
| **Guests** | Windows 10/11, Ubuntu 22.04, Rocky 9 (unattended) |

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│                         STAGING HOST (Online)                           │
├─────────────────────────────────────────────────────────────────────────┤
│  1. prepare      → Baseline snapshot (packages, users, repos)          │
│  2. install-kvm  → Hypervisor + kernel modules                         │
│  3. install-cape → CAPE + Python venv + community + intel sync         │
│  4. collect      → Overlay diff + wheels + guest files + SBOM + intel  │
│                                                                         │
│  OUTPUT: /srv/capev2-bundle.tar + .sha256                              │
└─────────────────────────────────────────────────────────────────────────┘
                                    │
                                    ▼  (Secure media transfer)
┌─────────────────────────────────────────────────────────────────────────┐
│                         TARGET HOST (Air-Gapped)                        │
├─────────────────────────────────────────────────────────────────────────┤
│  1. preflight    → Hardware/OS validation                              │
│  2. host         → Packages, DB, network, netsim, intel, theme, TUI    │
│  3. vm           → Create VMs, attach guest-tools ISOs                 │
│  4. guest prep   → Unattended install + agent (auto via cloud-init)    │
│  5. snapshot     → Clean snapshot for analysis                         │
│  6. start        → CAPE services + TUI dashboard                       │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Prerequisites

### Staging Host
- **OS**: Same distro/version/arch as target (e.g., Ubuntu 22.04 x86_64)
- **Resources**: 16GB+ RAM, 100GB+ disk, VT-x/AMD-V enabled
- **Network**: Internet access (HTTPS to GitHub, PyPI, MISP, YARA, Sigma repos)
- **Software**: `git`, `bash 4+`, `curl`, `sudo`

### Target Host
- **OS**: Identical to staging (same distro, version, arch)
- **Resources**: 32GB+ RAM, 1TB+ NVMe, 16+ CPU cores, VT-x/AMD-V **enabled in BIOS**
- **Network**: **Zero** external connectivity (true air-gap)
- **Access**: Local console or KVM/IPMI

### Media Transfer
- Encrypted USB drive, DVD, or secure data diode
- Transfer: `capev2-bundle.tar` + `capev2-bundle.tar.sha256`

---

## Quick Start

```bash
# ────────────────── STAGING (Online) ──────────────────
# 1. Interactive config
sudo ./tools/wizard/setup-wizard.sh

# 2. Build bundle
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf prepare
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf install-kvm
# REBOOT
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf install-cape
# REBOOT
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf collect

# 3. Version bundle
sudo ./tools/bundle-manager/bundle-manager.sh add /srv/capev2-bundle.tar /srv/capev2-bundle.tar.sha256

# 4. Transfer bundle.tar + .sha256 to target via secure media

# ────────────────── TARGET (Offline) ──────────────────
# 1. Pre-flight
sudo ./tools/preflight.sh

# 2. Unpack
sudo tar -xf capev2-bundle.tar -C /srv

# 3. Select bundle version
sudo ./tools/bundle-manager/bundle-manager.sh use capev2-20241217-143000-abc123

# 4. Deploy
sudo ./install-offline.sh -c config/capev2-airgap.conf host
# REBOOT
sudo ./install-offline.sh -c config/capev2-airgap.conf vm

# 5. Guest prep (auto via VNC → cloud-init/Autounattend.xml)

# 6. Snapshot & start
sudo ./install-offline.sh snapshot
sudo ./install-offline.sh start

# 7. Dashboard
cape-tui
```

---

## Detailed Staging (Online)

### Step 0: Configuration

Run the interactive wizard (recommended):
```bash
sudo ./tools/wizard/setup-wizard.sh
```

Or edit manually:
```bash
vim config/capev2-airgap.conf
```

**Critical settings:**
```ini
DISTRO="ubuntu-22.04"        # Must match target exactly
HYPERVISOR="kvm"             # kvm, esxi, virtualbox
NETSIM="inetsim"             # inetsim, fakenet, drop
CAPE_REF="master"            # Pin to specific commit for reproducibility
DB_PASSWORD="Str0ng-P@ss"    # CHANGE FROM DEFAULT
```

**VM definitions (example):**
```bash
VMS=(
  "win10   windows 192.168.30.101 /data/iso/Win10_22H2_English_x64.iso  4096 2 80 win10        x64 win10"
  "ubuntu  linux   192.168.30.102 /data/iso/ubuntu-22.04.5-live-server-amd64.iso 2048 2 40 ubuntu22.04  x64 ubuntu"
  "rocky   linux   192.168.30.103 /data/iso/Rocky-9.4-x86_64-dvd.iso    2048 2 40 rocky9       x64 rocky"
)
```

### Step 1: Prepare
```bash
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf prepare
```
- Snapshots package list, users, repos
- Configures local package cache

### Step 2: Install Hypervisor
```bash
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf install-kvm
```
- Installs `libvirtd`, `qemu-kvm`, `virt-install`, `inetsim`
- **Requires reboot** for kernel modules

### Step 3: Install CAPE
```bash
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf install-cape
```
- Runs `cape2.sh base` (core install)
- Creates Python venv, installs dependencies via poetry/uv
- Downloads community signatures, YARA rules, Suricata rules
- Syncs threat intel (MISP/YARA/Sigma) if configured
- **Requires reboot** for systemd services

### Step 4: Collect Bundle
```bash
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf collect
```
- Computes filesystem overlay (changes since prepare)
- Builds Python wheelhouse
- Packages guest tools (Windows Python, Linux debs/rpms)
- Generates SBOM (`meta/sbom.json`)
- Creates `SHA256SUMS` and final `capev2-bundle.tar`

### Step 5: Version & Verify
```bash
# Store with metadata
sudo ./tools/bundle-manager/bundle-manager.sh add /srv/capev2-bundle.tar /srv/capev2-bundle.tar.sha256

# Verify
sudo ./tools/bundle-manager/bundle-manager.sh verify
```

---

## Detailed Deployment (Offline)

### Step 1: Pre-Flight Validation
```bash
sudo ./tools/preflight.sh
```
Checks:
- CPU virtualization (VMX/SVM)
- Kernel modules (kvm, kvm_intel/amd)
- RAM (≥16GB), Disk (≥200GB free in `/var/lib/libvirt/images`)
- OS compatibility
- Required tools

### Step 2: Unpack Bundle
```bash
sudo tar -xf capev2-bundle.tar -C /srv
```
Creates `/srv/capev2-bundle/` with:
```
capev2-bundle/
├── packages/        # .deb/.rpm files
├── overlay/         # Filesystem diff (etc/, usr/, opt/, var/)
├── wheels/          # Python wheels
├── guest/           # Guest tools ISOs
├── intel/           # MISP/YARA/Sigma data
├── meta/            # Manifest, SBOM, distro, hypervisor info
└── SHA256SUMS
```

### Step 3: Select Bundle Version
```bash
# List available
./tools/bundle-manager/bundle-manager.sh list

# Set current
sudo ./tools/bundle-manager/bundle-manager.sh use capev2-20241217-143000-abc123
```
Creates symlink: `/srv/capev2-bundle → /srv/capev2-bundles/capev2-...`

### Step 4: Host Deployment
```bash
sudo ./install-offline.sh -c config/capev2-airgap.conf host
```
Runs:
1. `verify` — checksum validation
2. `packages` — install .deb/.rpm from bundle
3. `accounts` — create `cape` user, groups
4. `overlay` — apply filesystem overlay
5. `cape` — deploy CAPE code to `/opt/CAPEv2`
6. `python` — create venv, install wheels
7. `system` — systemd services, logrotate, cron
8. `database` — PostgreSQL + MongoDB init
9. `configure` — CAPE config (cape.conf, modules)
10. `network` — libvirt network `hostonly` (isolated bridge)
11. `netsim` — INetSim/FakeNet service
12. `intel` — deploy MISP/YARA/Sigma to `/opt/CAPEv2/data/intel/`
13. `theme` — install CAPE GUI theme
14. `tui` — install `cape-tui` dashboard

**Reboot required** after host phase.

### Step 5: VM Deployment
```bash
sudo ./install-offline.sh -c config/capev2-airgap.conf vm
```
For each VM in `VMS`:
1. Creates qcow2 disk
2. Builds guest-tools ISO (network config, prep scripts)
3. Runs `virt-install` with:
   - Anti-VM hardening (SMBIOS spoofing, CPUID masking)
   - Attached guest-tools ISO
   - Isolated network (`hostonly` bridge)
4. **Windows**: Boots with `Autounattend.xml` → fully unattended
5. **Linux**: Boots with cloud-init `user-data` → fully unattended

### Step 6: Guest Preparation (Automatic)

**Windows** (via `Autounattend.xml`):
- Partitions disk, creates `cape` user (admin)
- Enables WinRM, PowerShell execution policy
- On first logon: runs `prep-64bit.ps1` from guest-tools CD
- Installs CAPE agent, Python, Pillow, configures network

**Linux** (via cloud-init):
- Creates `cape` user, SSH access
- Installs `python3`, `curl`, `strace`
- Runs `prep-generic.sh` from guest-tools CD
- Installs CAPE agent, configures network

> Connect via VNC (ports 5900+) to monitor progress. No interaction needed.

### Step 7: Snapshot Clean State
```bash
sudo ./install-offline.sh snapshot
```
Creates libvirt snapshot named `clean` for each VM.

### Step 8: Start Analysis Services
```bash
sudo ./install-offline.sh start
```
Starts: `cape`, `cape-web`, `cape-rooter`, `cape-processor`, `inetsim-cape`

---

## Guest VM Preparation

### Windows (Autounattend.xml)
Location: `guest-prep/unattended/windows/Autounattend.xml`

Features:
- Unattended disk partitioning
- Local admin `cape` / `Password123!` (change in production)
- Timezone: UTC
- Auto-logon + first-logon commands
- Runs `prep-64bit.ps1` from `CAPEGUEST` labeled CD

Customize: Edit the XML, re-run staging `collect`.

### Linux (cloud-init)
Location: `guest-prep/unattended/linux/user-data.yaml`

Features:
- Autoinstall (Ubuntu) / cloud-init generic
- User `cape` with known password hash
- SSH enabled, password auth allowed
- Late-command runs `prep-generic.sh` from `CAPEGUEST` CD

### Manual Guest Prep (if unattended fails)
1. Connect VNC to VM
2. Mount guest-tools ISO (appears as `CAPEGUEST` drive)
3. **Windows**: Run PowerShell as admin → `.\prep-64bit.ps1 -AutoLogonPassword 'Password123!'`
4. **Linux**: `sudo bash /media/cape/CAPEGUEST/prep-generic.sh`
5. Reboot VM, verify agent connects to `192.168.30.1:8000`

---

## Operations & Maintenance

### Daily Operations

| Task | Command |
|------|---------|
| Check status | `sudo ./install-offline.sh status` |
| View dashboard | `cape-tui` |
| Submit sample | `curl -F "file=@sample.exe" http://<host>:8000/api/tasks/create/file/` |
| View reports | CAPE web UI: `http://<host>:8000` |

### Updating CAPE (Code Only)
```bash
# On staging: update CAPE_REF, re-run install-cape + collect
# On target: deploy new bundle, then:
sudo ./install-offline.sh -c config/capev2-airgap.conf cape
sudo ./install-offline.sh -c config/capev2-airgap.conf python
sudo ./install-offline.sh -c config/capev2-airgap.conf configure
sudo ./install-offline.sh start
```

### Updating Threat Intel
```bash
# On staging (online):
./intel/intel-driver.sh intel_sync_all
./stages/stage-online.sh -c config/capev2-airgap.conf collect

# Transfer new bundle to target
# On target:
sudo ./tools/bundle-manager/bundle-manager.sh add /srv/capev2-bundle.tar /srv/capev2-bundle.tar.sha256
sudo ./tools/bundle-manager/bundle-manager.sh use <new-version>
sudo ./intel/intel-driver.sh intel_install_all
```

### Guest Snapshot Rotation
```bash
# After N analyses, refresh guest to clean state:
sudo ./install-offline.sh vm win10    # Recreate single VM
sudo ./install-offline.sh snapshot    # Re-snapshot all
```

---

## Threat Intelligence

### MISP (IOCs)
**Config:**
```ini
MISP_URL="https://misp.your-org.com"
MISP_API_KEY="your-api-key"
MISP_VERIFY_SSL="true"
```

**Sync (staging):**
```bash
./intel/misp/misp-intel.sh misp_sync
```
Fetches events from last 30 days → `intel/misp/attributes.json`

**Deploy (target):**
```bash
./intel/misp/misp-intel.sh misp_import
```
Places IOCs at `/opt/CAPEv2/data/iocs/misp/misp_attributes.json`

### YARA Rules
**Sync:**
```bash
./intel/yara/yara-manager.sh yara_sync
```
Clones `Yara-Rules/rules` → compiles to `intel/yara/rules-compiled.yar`

**Deploy:**
```bash
./intel/yara/yara-manager.sh yara_install
```
Deploys to `/opt/CAPEv2/data/yara/`

**Manual scan:**
```bash
yara -r /opt/CAPEv2/data/yara/ /path/to/sample
```

### Sigma Rules
**Sync + convert:**
```bash
./intel/sigma/sigma-manager.sh sigma_sync
./intel/sigma/sigma-manager.sh sigma_to_yara
```
Converts `.yml` → heuristic YARA patterns (review required!)

**Deploy:**
```bash
./intel/sigma/sigma-manager.sh sigma_install
```
Raw rules at `/opt/CAPEv2/data/sigma/`

---

## GUI & TUI

### CAPE Web UI Theme
Custom theme at `gui/themes/default/cape-theme.css`:
- Indigo/orange branding
- Air-gap banner support
- Status badge colors

**Install:**
```bash
./gui/theme-install.sh install_theme
```

**Air-gap banner** (add to CAPE template):
```html
<div class="airgap-banner">AIR-GAPPED ENVIRONMENT — NO EXTERNAL NETWORK ACCESS</div>
```

### TUI Dashboard (`cape-tui`)
Real-time terminal dashboard on target host:

```bash
cape-tui
```

Tabs:
- **Overview** — CPU/RAM/Disk/Load + host info
- **Services** — systemd status (green/red)
- **VMs** — virsh list with state, IP, actions
- **Tasks** — CAPE analysis queue
- **Intel** — MISP/YARA/Sigma freshness
- **Bundle** — version list, rollback, verify

Keys: `r`=refresh, `q`=quit, `b`=bundle, `v`=VMs

---

## Bundle Management

### Commands
```bash
# Initialize store
./tools/bundle-manager/bundle-manager.sh init

# Add new bundle (after staging collect)
./tools/bundle-manager/bundle-manager.sh add /srv/capev2-bundle.tar /srv/capev2-bundle.tar.sha256

# List all versions
./tools/bundle-manager/bundle-manager.sh list

# Set current (symlink)
./tools/bundle-manager/bundle-manager.sh use capev2-20241217-143000-abc123

# Verify integrity
./tools/bundle-manager/bundle-manager.sh verify

# Rollback to previous deployed
./tools/bundle-manager/bundle-manager.sh rollback

# Prune old (keep 5 latest)
./tools/bundle-manager/bundle-manager.sh prune 5

# Show metadata
./tools/bundle-manager/bundle-manager.sh show
```

### Bundle Metadata (stored in `/srv/capev2-bundles/.meta/<version>.json`)
```json
{
  "version": "capev2-20241217-143000-abc123",
  "created": "2024-12-17T14:30:00Z",
  "git_ref": "abc123",
  "size_bytes": 4294967296,
  "sha256": "abcdef...",
  "distro": "ubuntu-22.04",
  "hypervisor": "kvm",
  "netsim": "inetsim",
  "cape_ref": "master",
  "deployed": true,
  "deployed_at": "2024-12-18T10:00:00Z",
  "deployed_host": "cape-target-01"
}
```

---

## Troubleshooting

### Common Issues

| Symptom | Cause | Fix |
|---------|-------|-----|
| `virt-install` fails | VT-x disabled in BIOS | Enable virtualization in BIOS |
| VM no network | `hostonly` network down | `virsh net-start hostonly` |
| CAPE web not loading | Service not started | `systemctl start cape-web` |
| Guest agent not connecting | Wrong IP/gateway | Verify VM IP matches config, gateway=192.168.30.1 |
| Intel stale | Not synced recently | Re-run staging `intel_sync_all` |
| Disk full | Old bundles | `bundle-manager prune 3` |
| GPG verify fails | Key not imported | `gpg --import public.key` |

### Diagnostic Collection
```bash
sudo ./tools/diagnostics.sh
```
Creates `/tmp/cape-diag-YYYYMMDD-HHMMSS.tar.gz` with:
- System info, services, logs
- Network config, iptables, virsh dump
- Redacted CAPE configs
- VM states

### Log Locations
```bash
# CAPE services
journalctl -u cape -u cape-web -u cape-rooter -u cape-processor -f

# Hypervisor
journalctl -u libvirtd -f

# Network sim
journalctl -u inetsim-cape -f

# Database
journalctl -u postgresql -u mongod -f
```

### Emergency Rollback
```bash
# If new bundle breaks things:
sudo ./tools/bundle-manager/bundle-manager.sh rollback
sudo reboot
# Restores previous working bundle automatically
```

---

## Advanced Topics

### Custom Driver Development
See [EXTENDING.md](EXTENDING.md) for:
- Adding new distro driver
- Adding new hypervisor driver
- Adding new netsim driver
- Adding new database driver

### CI/CD Pipeline
- **Workflow**: `.github/workflows/ci.yml`
- **Matrix**: `ci/matrix.yaml`
- **Triggers**: Push, schedule (weekly), manual dispatch
- **Artifacts**: Bundles (30 days), Diagnostics (7 days)
- **Release**: Auto-creates GitHub Release with bundles

### GitHub Pages Documentation
- **Config**: `mkdocs.yml`
- **Workflow**: `.github/workflows/docs.yml`
- **URL**: `https://dramitsinghindia.github.io/sandbox/`
- **Auto-deploys** on push to `docs/` or `mkdocs.yml`

### GPG Bundle Signing
```bash
# On staging (requires GPG key):
gpg --batch --yes --local-user <KEY_ID> --detach-sign --armor /srv/capev2-bundle/SHA256SUMS

# On target:
gpg --verify /srv/capev2-bundle/SHA256SUMS.asc /srv/capev2-bundle/SHA256SUMS
```

### SBOM (Software Bill of Materials)
Generated at `meta/sbom.json` during collect (CycloneDX format).
```bash
# View
jq . /srv/capev2-bundle/meta/sbom.json
```

---

## Reference

### Key Paths
| Purpose | Path |
|---------|------|
| Config | `config/capev2-airgap.conf` |
| Bundle store | `/srv/capev2-bundles/` |
| Current bundle | `/srv/capev2-bundle` (symlink) |
| CAPE install | `/opt/CAPEv2/` |
| Intel | `/opt/CAPEv2/data/intel/` |
| YARA rules | `/opt/CAPEv2/data/yara/` |
| VM disks | `/var/lib/libvirt/images/` |
| Guest tools ISOs | `/var/lib/libvirt/images/*-guest-tools.iso` |
| Logs | `journalctl -u cape -u cape-web -u libvirtd` |

### Useful Commands
```bash
# Status
sudo ./install-offline.sh status

# TUI
cape-tui

# Bundle list
./tools/bundle-manager/bundle-manager.sh list

# Intel freshness
ls -la /opt/CAPEv2/data/intel/

# Manual YARA scan
yara -r /opt/CAPEv2/data/yara/ /path/to/sample

# Diagnostics
sudo ./tools/diagnostics.sh
```

### Documentation Index
| Guide | File |
|-------|------|
| Quick Start | `QUICKSTART.md` |
| Architecture | `ARCHITECTURE.md` |
| Operations | `OPERATIONS.md` |
| Hardening | `HARDENING.md` |
| Advanced Orchestration | `ADVANCED_ORCHESTRATION.md` |
| Threat Intelligence | `THREAT_INTEL.md` |
| GUI Customization | `GUI_CUSTOMIZATION.md` |
| Testing | `TESTING.md` |
| This Guide | `USER_GUIDE.md` |

---

## Support

- **Issues**: https://github.com/dramitsinghindia/sandbox/issues
- **Discussions**: https://github.com/dramitsinghindia/sandbox/discussions
- **Security**: See `SECURITY.md` for responsible disclosure