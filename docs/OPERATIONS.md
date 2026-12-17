# Operational Guide

This document covers the end-to-end operational workflow for maintaining a CAPEv2 air-gapped lab.

## 1. Staging Workflow (Online)

The staging host is used to "snapshot" the internet-connected state of CAPE and its dependencies.

### Configuration
Edit `config/capev2-airgap.conf` to set:
- `DISTRO`: Must match your target air-gapped host (e.g., `ubuntu-22.04`).
- `CAPE_REF`: Pin to a specific git hash or tag for reproducibility.
- `VMS`: Define the VMs you intend to deploy.

### Execution
```bash
# Prepare the baseline
sudo ./stages/stage-online.sh prepare

# Install KVM and dependencies
sudo ./stages/stage-online.sh install-kvm
sudo reboot

# Install CAPE and Python environment
sudo ./stages/stage-online.sh install-cape
sudo reboot

# (Optional but Recommended) Test CAPE here with a sample to ensure functionality

# Collect the bundle
sudo ./stages/stage-online.sh collect
```

The resulting `/srv/capev2-bundle.tar` and `.sha256` are your transfer artifacts.

---

## 2. Deployment Workflow (Offline)

Transfer the bundle to the air-gapped host via secure media.

### Integrity Check
```bash
sha256sum -c capev2-bundle.tar.sha256
```

### Pre-flight Validation
Run the validator to ensure the host hardware is ready:
```bash
sudo ./tools/preflight.sh
```

### Installation
```bash
# Unpack the bundle to /srv/capev2-bundle
sudo tar -xf capev2-bundle.tar -C /srv

# 1. Setup host OS, DB, and network
sudo ./install-offline.sh host
sudo reboot

# 2. Provision VMs
sudo ./install-offline.sh vm

# 3. Guest Preparation
# Connect via VNC (ports 5900, 5901, etc.)
# Run guest-prep scripts from the attached CD.
```

### Snapshotting
Once guests are ready and agents are responding:
```bash
sudo ./install-offline.sh snapshot
```

---

## 3. Maintenance & Troubleshooting

### Diagnostic Collection
If something fails, collect a sanitized diagnostic package:
```bash
sudo ./tools/diagnostics.sh
```
This generates a tarball in `/tmp/` that can be moved to the low-side for analysis.

### Updating CAPE
To update CAPE without rebuilding guests:
1. Update `CAPE_REF` on the staging host.
2. Run `install-cape` and `collect` on staging.
3. Transfer the new bundle.
4. On the air-gapped host, run specific steps:
   ```bash
   sudo ./install-offline.sh cape
   sudo ./install-offline.sh python
   sudo ./install-offline.sh configure
   sudo ./install-offline.sh start
   ```

## 4. Resource Sizing Recommendations

| Component | Minimum | Recommended |
|-----------|---------|-------------|
| RAM | 16 GB | 32 GB+ |
| CPU | 8 Cores | 16 Cores+ |
| Storage (NVMe/SSD) | 500 GB | 1 TB+ |
| Network | 1 Gbps (Staging) | 1 Gbps+ |
