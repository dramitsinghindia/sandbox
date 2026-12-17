# CAPEv2 Air-Gapped Build Kit - Architecture

## Overview

This project provides a modular, driver-based framework for building CAPEv2 malware analysis environments on air-gapped networks. It supports multiple host distributions, hypervisors, network simulators, and guest operating systems through a plugin architecture.

## Core Design Principles

1. **Driver-Based Abstraction**: All platform-specific logic is encapsulated in drivers with well-defined interfaces
2. **Configuration over Code**: Behavior controlled via declarative configuration files
3. **Reproducible Builds**: Staging captures exact package versions, overlays, and Python wheels
4. **No Network at Deploy Time**: Offline host installs entirely from local bundle
5. **Matrix Testing**: CI/CD validates across distro × hypervisor × guest combinations

## Directory Structure

```
capev2-airgap/
├── config/                 # Main configuration
│   └── capev2-airgap.conf  # Primary config (distro, hypervisor, netsim, VMs)
├── distro/                 # Distro-specific configs (package names, services)
│   ├── debian-12.conf
│   ├── ubuntu-22.04.conf
│   ├── rocky-9.conf
│   └── ...
├── hypervisor/             # Hypervisor-specific configs
│   ├── kvm.conf
│   ├── esxi.conf
│   └── virtualbox.conf
├── lib/                    # Core libraries
│   ├── core.sh             # Logging, config loading, utilities
│   └── bundle.sh           # Bundle operations (create, verify, extract)
├── drivers/                # Driver implementations
│   ├── distro/             # debian.sh, rhel.sh
│   ├── hypervisor/         # kvm.sh, esxi.sh, virtualbox.sh
│   ├── netsim/             # inetsim.sh, fakenet.sh
│   └── database/           # postgresql.sh, mongodb.sh
├── guest-prep/             # Guest preparation scripts
│   ├── windows/
│   │   ├── prep.ps1        # 32-bit Python (legacy)
│   │   └── prep-64bit.ps1  # 64-bit Python (modern)
│   ├── linux/
│   │   └── prep-generic.sh # Unified Linux prep
│   └── matrix.yaml         # Guest OS → prep script mapping
├── stages/                 # Main orchestration scripts
│   ├── stage-online.sh     # Staging (online) host
│   └── install-offline.sh  # Air-gapped target host
├── ci/                     # CI/CD
│   ├── matrix.yaml         # Build matrix definition
│   ├── pipeline.yml        # GitHub Actions workflow
│   └── test-acceptance.sh  # Post-deploy validation
└── docs/                   # Documentation
```

## Driver Interface Contracts

### Distro Driver (`drivers/distro/*.sh`)

Required functions:
- `distro_id()` → "debian"|"rhel"
- `distro_version()` → version string
- `pkg_update()`, `pkg_install()`, `pkg_install_local()`, `pkg_download()`, `pkg_list_installed()`, `pkg_repack()`, `pkg_create_repo()`, `pkg_disable_online_sources()`
- `svc_enable_now()`, `svc_disable_now()`, `svc_exists()`, `svc_map_logical_to_system()`
- `sys_configure_tcpdump()`, `sys_configure_libvirt()`, `sys_configure_firewall()`, `sys_configure_selinux()`, `sys_configure_apparmor()`
- `net_create_isolated()`, `net_start()`, `net_autostart()`
- `db_setup_postgresql()`, `db_setup_mongodb()`
- `py_ensure_version()`, `py_create_venv()`, `py_install_wheels()`, `py_detect_pkg_manager()`
- `overlay_paths()`, `overlay_exclude_regex()`
- `staging_keep_debs()`, `staging_install_helpers()`

### Hypervisor Driver (`drivers/hypervisor/*.sh`)

Required functions:
- `hv_detect()`, `hv_name()`, `hv_check_requirements()`
- `vm_exists()`, `vm_create()`, `vm_start()`, `vm_stop()`, `vm_delete()`
- `vm_snapshot_create()`, `vm_snapshot_delete()`, `vm_snapshot_exists()`
- `vm_get_vnc_display()`, `vm_get_ip()`, `vm_list()`, `vm_state()`
- `net_create()`, `net_start()`, `net_autostart()`, `net_exists()`, `net_delete()`
- `hv_build_guest_tools_iso()`, `hv_get_console_info()`

### Network Simulation Driver (`drivers/netsim/*.sh`)

Required functions:
- `netsim_configure(config)`, `netsim_start()`, `netsim_stop()`, `netsim_status()`, `netsim_logs()`

### Database Driver (`drivers/database/*.sh`)

Required functions:
- `db_postgresql_setup()`, `db_postgresql_start()`, `db_postgresql_stop()`, `db_postgresql_status()`
- `db_mongodb_setup()`, `db_mongodb_start()`, `db_mongodb_stop()`, `db_mongodb_status()`

## Bundle Format

The staging process produces a self-contained bundle at `$BUNDLE_DIR`:

```
capev2-bundle/
├── debs/                    # .deb packages (Debian) or rpms/ (RHEL)
├── wheels/                  # Python wheels (platform-independent)
├── wheels-poetry/           # Poetry wheels (if poetry pkg manager)
├── tools/                   # uv binary, etc.
├── guest/
│   ├── windows/
│   │   ├── python-*.exe     # 32-bit Python installer
│   │   ├── wheels/          # Win32 + win64 wheels
│   │   ├── agent.py
│   │   ├── prep.ps1
│   │   └── prep-64bit.ps1
│   └── linux/
│       ├── agent.py
│       ├── prep-generic.sh
│       ├── debs/            # Ubuntu guest packages
│       └── rpms/            # RHEL guest packages
├── meta/
│   ├── packages.txt         # pkg=version list
│   ├── accounts.json        # users/groups created
│   ├── overlay.list         # files in overlay.tar.gz
│   ├── overlay.tar.gz       # filesystem overlay
│   ├── cape-tree.tar.gz     # CAPE source tree
│   ├── cape-commit          # git commit hash
│   ├── built-at             # ISO8601 timestamp
│   ├── python-version       # e.g., "3.11"
│   ├── pkg-manager          # "poetry" or "uv"
│   ├── requirements.freeze  # pip freeze output
│   ├── wheel-failures.txt   # failed wheel builds
│   └── execstart-binaries.txt # systemd ExecStart paths
├── scripts/                 # All orchestration scripts
├── SHA256SUMS               # checksums of all files
└── .staging-state/          # internal staging state
```

Transfer artifact: `capev2-bundle.tar` + `capev2-bundle.tar.sha256`

## Configuration Flow

1. **Main Config** (`config/capev2-airgap.conf`): Sets `DISTRO`, `HYPERVISOR`, `NETSIM`, `VMS` array
2. **Distro Config** (`distro/<DISTRO>.conf`): Sets driver paths, package names, service names
3. **Hypervisor Config** (`hypervisor/<HYPERVISOR>.conf`): Sets driver path, hypervisor-specific options
4. **Driver Scripts** sourced at runtime, providing all platform-specific implementations

## Adding a New Distro

1. Create `distro/<new-distro>.conf` with package names, service names, driver paths
2. Implement `drivers/distro/<new-distro>.sh` if not covered by debian/rhel family
3. Add entry to `ci/matrix.yaml` for CI testing
4. Test with `DISTRO=<new-distro> ./stages/stage-online.sh prepare`

## Adding a New Hypervisor

1. Create `hypervisor/<new-hypervisor>.conf`
2. Implement `drivers/hypervisor/<new-hypervisor>.sh` with full interface
3. Add to `ci/matrix.yaml`
4. Test with `HYPERVISOR=<new-hypervisor> ./install-offline.sh vm`

## Adding a New Guest OS

1. Add entry to `guest-prep/matrix.yaml` with:
   - `name`, `platform`, `family` (debian/rhel)
   - `os_variants` per hypervisor
   - `prep_script` (prep-generic.sh for Linux, prep-64bit.ps1 for Windows)
   - `iso_pattern` for ISO discovery
2. Ensure ISO is available at staging and target
3. Add to `VMS` array in main config or guest set

## CI/CD Matrix

The `ci/matrix.yaml` defines the cross-product of:
- Distros: ubuntu-22.04, ubuntu-24.04, debian-12, rocky-9, alma-9
- Hypervisors: kvm, esxi, virtualbox
- Network sims: inetsim, fakenet
- Guest sets: minimal, standard, extended, windows_only, linux_only

Each matrix cell produces an independent bundle artifact.

## Security Considerations

- Bundles are checksummed (SHA256) at creation and verified on deploy
- Offline host disables online package repositories
- Guest VMs run on isolated libvirt network with no internet access
- Network simulation (INetSim/FakeNet) provides controlled fake internet
- SELinux/AppArmor configured for CAPE compatibility
- Database passwords set via config (change defaults!)

## Extending for New Scenarios

### Controller/Worker Split
- Deploy CAPE web/processor on controller host
- Deploy hypervisor + VMs on worker hosts
- Use `qemu+ssh://` or libvirt remote for VM management
- Shared storage (NFS) for analysis results

### HA Controller
- PostgreSQL Patroni cluster
- MongoDB Replica Set
- CAPE web behind load balancer
- Shared config via etcd/Consul

### Ephemeral/CI Analysis
- `install-offline.sh deploy` → create VMs from template
- `install-offline.sh analyze <sample>` → submit, wait, collect
- `install-offline.sh destroy` → cleanup

### ARM64 / Apple Silicon
- Staging on macOS with Virtualization.framework
- Target on Graviton/aarch64 servers
- Guest OSes: Windows ARM64, Linux ARM64
- CAPE agent must support aarch64