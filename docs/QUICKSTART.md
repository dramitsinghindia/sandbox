# Quick Start Reference Card

## One-Page Cheat Sheet for CAPEv2 Air-Gap Deployment

---

### 1. Prerequisites
| Host | Requirements |
|------|--------------|
| **Staging** | Internet-connected, same distro/arch as target (Ubuntu 22.04+, Rocky 9+, etc.) |
| **Target** | Air-gapped, identical OS, 16GB+ RAM, 500GB+ NVMe, VT-x/AMD-V enabled |

---

### 2. Staging (Online) — Run as root

```bash
# 0. Interactive setup (generates config)
sudo ./tools/wizard/setup-wizard.sh

# 1. Prepare baseline
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf prepare

# 2. Install hypervisor
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf install-kvm
# REBOOT

# 3. Install CAPE + Python + Community + Intel
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf install-cape
# REBOOT

# 4. Collect bundle (includes MISP/YARA/Sigma intel)
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf collect

# 5. Store versioned bundle
sudo ./tools/bundle-manager/bundle-manager.sh add /srv/capev2-bundle.tar /srv/capev2-bundle.tar.sha256

# 6. Transfer bundle.tar + bundle.tar.sha256 to target via secure media
```

---

### 3. Target (Offline) — Run as root

```bash
# 0. Pre-flight check
sudo ./tools/preflight.sh

# 1. Unpack bundle
sudo tar -xf capev2-bundle.tar -C /srv

# 2. Set current bundle version
sudo ./tools/bundle-manager/bundle-manager.sh use capev2-20241217-143000-abc123

# 3. Deploy host (DB, network, intel, theme, TUI)
sudo ./install-offline.sh -c config/capev2-airgap.conf host
# REBOOT

# 4. Deploy VMs
sudo ./install-offline.sh -c config/capev2-airgap.conf vm

# 5. Guest prep (connect via VNC to each VM)
# Windows: runs Autounattend.xml → auto-installs → runs prep-64bit.ps1
# Linux:   cloud-init runs prep-generic.sh automatically

# 6. Snapshot clean state
sudo ./install-offline.sh snapshot

# 7. Start analysis services
sudo ./install-offline.sh start

# 8. Launch TUI dashboard
cape-tui
```

---

### 4. Daily Operations

| Task | Command |
|------|---------|
| Check status | `sudo ./install-offline.sh status` |
| View TUI dashboard | `cape-tui` |
| List bundles | `./tools/bundle-manager/bundle-manager.sh list` |
| Rollback bundle | `./tools/bundle-manager/bundle-manager.sh rollback` |
| Verify bundle | `./tools/bundle-manager/bundle-manager.sh verify` |
| Collect diagnostics | `sudo ./tools/diagnostics.sh` |
| Refresh intel (staging) | `sudo ./intel/intel-driver.sh intel_sync_all` |

---

### 5. Key Paths

| Purpose | Path |
|---------|------|
| Config | `config/capev2-airgap.conf` |
| Bundles | `/srv/capev2-bundles/` |
| Current bundle | `/srv/capev2-bundle` (symlink) |
| CAPE install | `/opt/CAPEv2/` |
| Intel (MISP/YARA/Sigma) | `/opt/CAPEv2/data/intel/` |
| YARA rules | `/opt/CAPEv2/data/yara/` |
| VM disks | `/var/lib/libvirt/images/` |
| Guest tools ISOs | `/var/lib/libvirt/images/*-guest-tools.iso` |
| Logs | `journalctl -u cape -u cape-web -u libvirtd` |

---

### 6. Troubleshooting

| Symptom | Fix |
|---------|-----|
| VM no network | Check `virsh net-list`, `virsh net-start hostonly` |
| CAPE web not loading | `systemctl status cape-web`, check port 8000 |
| Guest agent not connecting | Verify VM IP matches config, check agent port 8000 |
| Intel stale | Re-run staging `intel_sync_all`, transfer new bundle |
| Disk full | `./tools/bundle-manager/bundle-manager.sh prune 3` |

---

### 7. Threat Intel Commands

```bash
# Staging: sync all
./intel/intel-driver.sh intel_sync_all

# Staging: MISP only
./intel/misp/misp-intel.sh misp_sync

# Target: deploy all
./intel/intel-driver.sh intel_install_all

# Manual YARA scan
yara -r /opt/CAPEv2/data/yara/ /path/to/sample
```

---

### 8. GitHub Actions (CI/CD)

```bash
# Trigger build manually
gh workflow run "CAPEv2 Air-Gapped Build Matrix" \
  -f cape_ref=master \
  -f distro=ubuntu-22.04 \
  -f hypervisor=kvm \
  -f dry_run=false
```

---

### 9. Documentation

| Topic | File |
|-------|------|
| Architecture | `docs/ARCHITECTURE.md` |
| Operations | `docs/OPERATIONS.md` |
| Hardening | `docs/HARDENING.md` |
| Advanced Orchestration | `docs/ADVANCED_ORCHESTRATION.md` |
| Threat Intelligence | `docs/THREAT_INTEL.md` |
| GUI Customization | `docs/GUI_CUSTOMIZATION.md` |
| Quick Start (this) | `docs/QUICKSTART.md` |

---

### 10. Emergency Rollback

```bash
# On target host, if new bundle breaks things:
sudo ./tools/bundle-manager/bundle-manager.sh rollback
sudo reboot
# Restores previous working bundle automatically
```