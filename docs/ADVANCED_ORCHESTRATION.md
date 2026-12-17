# Advanced Orchestration & Automation

This guide covers advanced enterprise features for fully automating your CAPEv2 lab.

## 1. Unattended Guest Provisioning

To achieve "lights-out" provisioning, we use automated installer seeds.

### Windows (Autounattend.xml)
The kit includes `guest-prep/unattended/windows/Autounattend.xml`. 
1. **How it works**: Mount this XML file in the `autounattend` section of the Windows ISO or as a floppy drive during boot.
2. **Features**: Automatically formats the disk, creates the `cape` user, enables WinRM/PowerShell, and automatically invokes `prep-64bit.ps1` from the CAPEGUEST tools CD upon first boot.

### Linux (Cloud-init / Autoinstall)
The kit includes `guest-prep/unattended/linux/user-data.yaml`.
1. **How it works**: Use with Ubuntu `autoinstall` or generic Cloud-init ISOs.
2. **Features**: Automates the OS installation, sets the `cape` user password, installs essential packages (`python3`, `curl`), and runs `prep-generic.sh` using `late-commands`.

---

## 2. API Smoke Testing

Verify your deployment automatically using `ci/test-api-smoke.py`.

### Execution
```bash
export CAPE_API_URL="http://<target-host>:8000"
python3 ci/test-api-smoke.py
```
This script submits a dummy Python file to the CAPE API, polls the status endpoint until the report is generated, and validates successful completion.

---

## 3. Advanced Network Simulation & PCAP

### Traffic Sinkhole
By default, the `drivers/netsim/inetsim.sh` driver routes traffic to INetSim. 
For dynamic analysis, you can customize `/etc/inetsim/inetsim.conf` to redirect specific domains to your analysis server, providing a "sinkhole" effect.

### Automated PCAP
To ensure all analysis traffic is captured:
1. Update `drivers/hypervisor/kvm.sh` to trigger a `tcpdump` session on the bridge interface (`virbr1`) scoped to the specific VM's IP *before* starting the analysis.
2. Move the generated `.pcap` file to the CAPE task's storage directory upon analysis completion.

---

## 4. Telemetry & Monitoring

We recommend installing Prometheus `node-exporter` on the host to monitor the air-gap lab health.

### Installation
Add to your distro driver's `pkg_install` list:
```bash
# Debian
pkg_install prometheus-node-exporter
# RHEL
pkg_install golang-github-prometheus-node-exporter
```

### Metrics to Track
- **CPU/RAM Usage**: Monitor VM pressure.
- **Disk IOPS**: High IOPS often indicate heavy log writing.
- **CAPE Queue Length**: Number of tasks pending analysis.
- **Task Success/Failure Rate**: Alert on high failure rates which indicate agent connectivity issues.
