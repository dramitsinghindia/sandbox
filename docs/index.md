# CAPEv2 Air-Gap Build Kit

Welcome to the official documentation for the **CAPEv2 Air-Gap Build Kit**. This toolkit provides an enterprise-grade, modular, driver-based framework for deploying offline malware analysis environments.

## Quick Links

- [Architecture Overview](ARCHITECTURE.md) - Understand the core design, drivers, and directory structure.
- [Operations Guide](OPERATIONS.md) - Step-by-step instructions for staging and offline deployment.
- [Hardening & Security](HARDENING.md) - Anti-VM evasion, GPG signing, and network isolation.
- [Advanced Orchestration](ADVANCED_ORCHESTRATION.md) - Unattended provisioning, API smoke tests, and telemetry.

## Features at a Glance

| Category | Capability |
|---|---|
| **Multi-Distro** | Supports Debian 12, Ubuntu 22.04/24.04, Rocky Linux 9, AlmaLinux 9, RHEL 9 |
| **Multi-Hypervisor** | KVM/libvirt, VMware ESXi (via `govc`), VirtualBox |
| **Security** | GPG bundle signing, CycloneDX SBOM generation, SMBIOS/CPUID stealth |
| **Automation** | Unattended Windows/Linux installs, API smoke testing, CI/CD pipeline |
