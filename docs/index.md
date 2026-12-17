# CAPEv2 Air-Gap Build Kit

Welcome to the official documentation for the **CAPEv2 Air-Gap Build Kit**. This toolkit provides an enterprise-grade, modular, driver-based framework for deploying offline malware analysis environments.

## Quick Links

- [Quick Start](QUICKSTART.md) — One-page cheat sheet for daily operations.
- [User Guide](USER_GUIDE.md) — Complete end-to-end deployment and operations guide.
- [Architecture Overview](ARCHITECTURE.md) - Understand the core design, drivers, and directory structure.
- [Operations Guide](OPERATIONS.md) - Step-by-step instructions for staging and offline deployment.
- [Hardening & Security](HARDENING.md) - Anti-VM evasion, GPG signing, and network isolation.
- [Advanced Orchestration](ADVANCED_ORCHESTRATION.md) - Unattended provisioning, API smoke tests, and telemetry.
- [Threat Intelligence](THREAT_INTEL.md) - MISP IOC syncing, YARA rules, and Sigma rule conversion.
- [GUI Customization](GUI_CUSTOMIZATION.md) - Enterprise CAPEv2 web theme and branding.
- [Testing](TESTING.md) - Test strategy, running tests locally, CI/CD validation.

## Features at a Glance

| Category | Capability |
|---|---|
| **Multi-Distro** | Supports Debian 12, Ubuntu 22.04/24.04, Rocky Linux 9, AlmaLinux 9, RHEL 9 |
| **Multi-Hypervisor** | KVM/libvirt, VMware ESXi (via `govc`), VirtualBox |
| **Security** | GPG bundle signing, CycloneDX SBOM generation, SMBIOS/CPUID stealth, MISP/YARA/Sigma intel |
| **Automation** | Unattended Windows/Linux installs, API smoke testing, CI/CD pipeline |
| **GUI** | Enterprise CAPEv2 web theme, air-gap indicator banner, organizational branding |
