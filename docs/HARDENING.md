# Hardening & Security

This document outlines the security and stealth measures implemented in the build kit.

## 1. Anti-VM Evasion (Stealth)

Malware often looks for virtualization artifacts. The `drivers/hypervisor/kvm.sh` driver implements the following countermeasures:

### SMBIOS Masking
The VM BIOS is configured to look like legitimate physical hardware rather than QEMU:
- **Manufacturer**: `Dell Inc.`
- **Product**: `OptiPlex 7090`
- **Version**: `1.0.0`

### CPU Masking
Hypervisor signatures in the CPU are hidden:
- `kvm=off`: Disables the KVM leaf in the CPUID.
- `hv_vendor_id=genuineintel`: Replaces the Hyper-V vendor ID with a standard Intel string.

### MAC Address Strategy
It is recommended to use MAC addresses in the `config/capev2-airgap.conf` that match common physical NIC vendors (e.g., Dell, HP, Intel) rather than the default `52:54:00` (QEMU) prefix.

---

## 2. Air-Gap Integrity

### GPG Bundle Signing
To prevent "supply chain" attacks on your transfer media, you can sign your bundles:

1. **On Staging**:
   ```bash
   # Add your GPG key ID to bundle.sh or call sign_bundle manually
   ./lib/bundle.sh sign_bundle <KEY_ID>
   ```
2. **On Target**:
   The `verify_bundle_signature` function in `lib/bundle.sh` can be called during the `host` phase to ensure the `SHA256SUMS` file matches the detached signature (`SHA256SUMS.asc`).

### SBOM (Software Bill of Materials)
A CycloneDX SBOM is generated at `meta/sbom.json` during the collection phase. This allows security teams to audit every software component and library entering the air-gap.

---

## 3. Network Isolation

### The Analysis Bridge
The kit creates a dedicated libvirt network (default name: `hostonly`) which is:
- **Isolated**: No NAT, no forwarding, and no DHCP.
- **Firewalled**: Host-only bridge (`virbr1`) is isolated via `iptables`/`nftables` rules created by libvirt.

### Simulation vs. Routing
- **INetSim**: Provides fake DNS, HTTP, SMTP, etc., ensuring malware "thinks" it has internet access without any actual leakage.
- **FakeNet-NG**: A modern Python-based alternative for richer traffic manipulation.
- **Drop**: Simply drops all traffic, useful for static analysis or if only host-based behavioral data is needed.

## 4. Redaction

The `tools/diagnostics.sh` script automatically redacts sensitive passwords (e.g., `DB_PASSWORD`) from configuration files before packaging them for off-site analysis.
