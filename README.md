# CAPEv2 Air-Gap Build Kit (Modular)

A professional-grade, driver-based framework for deploying **CAPEv2** malware analysis environments in **air-gapped (offline)** networks. This build kit is designed for reproducibility, scalability, and portability across diverse enterprise infrastructure.

## Features

*   **Modular Driver Architecture**: Decoupled components for host OS, hypervisors, network simulation, and databases.
*   **Multi-Distro Support**: Built-in support for Debian/Ubuntu (APT) and RHEL/Rocky/Alma (DNF) families.
*   **Multi-Hypervisor Support**: Native support for **KVM/libvirt**, **VMware ESXi** (via `govc`), and **VirtualBox**.
*   **Automated Guest Prep**: Unified Linux prep (`prep-generic.sh`) and modern Windows 64-bit support.
*   **Reproducible Builds**: Staging captures exact package versions, filesystem overlays, and Python wheels to ensure target environment parity.
*   **CI/CD Ready**: Includes a matrix-based GitHub Actions pipeline for automated bundle generation and acceptance testing.

## Documentation

Full architectural details, driver interfaces, and extension guides are available in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Getting Started

### 1. Prerequisites
- **Staging Host**: Internet-connected machine (Ubuntu 22.04+, RHEL 9+, etc.).
- **Target Host**: Identical OS and architecture as the staging host.
- **Git** and **Bash** (v4+).

### 2. Staging (Online)
Prepare the environment on the staging host:
```bash
# 1. Prepare baseline
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf prepare

# 2. Install hypervisor & CAPE
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf install-kvm
# [REBOOT]
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf install-cape
# [REBOOT]

# 3. Collect bundle
sudo ./stages/stage-online.sh -c config/capev2-airgap.conf collect
```

### 3. Deploying (Offline)
Transfer `capev2-bundle.tar` to the air-gapped target host:
```bash
# 1. Setup host
sudo ./install-offline.sh -b /path/to/bundle host
# [REBOOT]

# 2. Deploy VMs
sudo ./install-offline.sh -b /path/to/bundle vm

# 3. Prepare guests (connect via VNC/Console)
# Run appropriate prep script from CAPEGUEST CD

# 4. Snapshot & Start
sudo ./install-offline.sh snapshot
sudo ./install-offline.sh start
```

## Contributing
See [docs/EXTENDING.md](docs/EXTENDING.md) for instructions on adding new drivers, distros, or hypervisors.

## License
MIT (or reference the original CAPEv2 license)
