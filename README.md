# CAPEv2 Air-Gap Build Kit (Modular)

A professional-grade, driver-based framework for deploying **CAPEv2** malware analysis environments in **air-gapped (offline)** networks. This build kit is designed for reproducibility, scalability, and portability across diverse enterprise infrastructure.

## Features

*   **Modular Driver Architecture**: Decoupled components for host OS, hypervisors, network simulation, and databases.
*   **Multi-Distro Support**: Built-in support for Debian/Ubuntu (APT) and RHEL/Rocky/Alma (DNF) families.
*   **Multi-Hypervisor Support**: Native support for **KVM/libvirt**, **VMware ESXi** (via `govc`), and **VirtualBox**.
*   **Automated Guest Prep**: Unified Linux prep (`prep-generic.sh`) and modern Windows 64-bit support.
*   **Reproducible Builds**: Staging captures exact package versions, filesystem overlays, and Python wheels to ensure target environment parity.
*   **CI/CD Ready**: Includes a matrix-based GitHub Actions pipeline for automated bundle generation and acceptance testing.
*   **Threat Intelligence**: Integrated **MISP** IOC syncing, **YARA** rule management, and **Sigma** rule conversion for offline malware detection.
*   **GUI Customization**: Enterprise CAPEv2 web theme with air-gap visual indicators and organizational branding support.
*   **TUI Dashboard**: Real-time terminal dashboard (`cape-tui`) for air-gapped host monitoring.
*   **Bundle Versioning**: Git-like bundle management with rollback, verification, and pruning.
*   **Comprehensive Testing**: ShellCheck linting, BATS unit tests, integration matrix, acceptance validation.

## Documentation

A beautiful, hosted version of this documentation is automatically deployed to your GitHub Pages site. You can also view the raw documentation in the `docs/` folder:

- [Documentation Index](docs/index.md)
- [Quick Start](docs/QUICKSTART.md)
- [User Guide](docs/USER_GUIDE.md)
- [Architecture Overview](docs/ARCHITECTURE.md)
- [Operations Guide](docs/OPERATIONS.md)
- [Hardening & Security](docs/HARDENING.md)
- [Advanced Orchestration](docs/ADVANCED_ORCHESTRATION.md)
- [Threat Intelligence](docs/THREAT_INTEL.md)
- [GUI Customization](docs/GUI_CUSTOMIZATION.md)
- [Testing](docs/TESTING.md)

## Testing

### Local Testing
```bash
# Static analysis (ShellCheck)
shellcheck stages/stage-online.sh

# Unit tests (BATS)
bats tests/unit/

# Bundle verification
./tools/bundle-manager/bundle-manager.sh verify

# Pre-flight check
sudo ./tools/preflight.sh
```

### CI/CD Pipeline
- **Matrix builds**: Ubuntu 22.04, Rocky 9 × KVM, ESXi
- **Stages**: Lint → Prepare → Install KVM → Install CAPE → Collect → Acceptance
- **Artifacts**: Bundles (30 days), Diagnostics on failure (7 days)
- **Trigger**: Push, weekly schedule, or manual dispatch

```bash
# Manual trigger via GitHub CLI
gh workflow run "CAPEv2 Air-Gapped Build Matrix" \
  -f cape_ref=master \
  -f distro=ubuntu-22.04 \
  -f hypervisor=kvm \
  -f dry_run=false
```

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

## Contributors

<table>
  <tr>
    <td align="center"><a href="https://github.com/dramitsinghindia"><img src="https://github.com/dramitsinghindia.png" width="100px;" alt=""/><br /><sub><b>dramitsinghindia</b></sub></a><br />?? ?? ?? ??? ?? ??</td>
  </tr>
</table>

See [CONTRIBUTORS.md](CONTRIBUTORS.md) for full contributor details.
