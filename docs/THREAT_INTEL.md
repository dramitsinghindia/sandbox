# Threat Intelligence Integration

This guide covers integrating **MISP**, **YARA**, and **Sigma** threat intelligence into your air-gapped CAPEv2 lab.

All intelligence is synced on the internet-connected staging host, bundled with the transfer package, and deployed offline on the air-gapped host. This ensures zero network leakage from the secure lab.

---

## 1. MISP Threat Intelligence

MISP (Malware Information Sharing Platform) provides IOCs (IPs, domains, hashes, URLs) that can be imported into CAPE for enrichment.

### Configuration

Add to `config/capev2-airgap.conf`:

```ini
[misp]
MISP_URL=https://misp.your-org.com
MISP_API_KEY=your_api_key_here
MISP_VERIFY_SSL=true
```

### Workflow

**On Staging (online host):**
```bash
# Sync indicators from MISP
./intel/intel-driver.sh intel_sync_all
# or run MISP only:
./intel/misp/misp-intel.sh misp_sync
```

**On Air-Gapped Host:**
```bash
# After installing the bundle
./intel/intel-driver.sh intel_install_all
# or run MISP only:
./intel/misp/misp-intel.sh misp_import
```

### Where IOCs Land

MISP attributes are written to:
```
/opt/CAPEv2/data/iocs/misp/misp_attributes.json
```

CAPE can be configured to consume these as local enrichment sources during analysis.

---

## 2. YARA Rules

YARA rules enable pattern-based malware detection and classification inside CAPE analysis tasks.

### Configuration

```ini
[yara]
YARA_RULES_DIR=https://github.com/Yara-Rules/rules
```

### Workflow

**On Staging:**
```bash
./intel/yara/yara-manager.sh yara_sync
```

This clones the YARA rules repo, concatenates all `.yar`/`.yara` files into a single compiled master ruleset:
```
intel/yara/rules-compiled.yar
```

**On Air-Gapped Host:**
```bash
./intel/yara/yara-manager.sh yara_install
```

Rules are deployed to:
```
/opt/CAPEv2/data/yara/
```

Scan manually:
```bash
yara -r /opt/CAPEv2/data/yara/ /path/to/sample
```

---

## 3. Sigma Rules

Sigma is a generic signature format for SIEM detection rules. CAPEv2 does not natively consume Sigma, so this kit converts Sigma rules to YARA-compatible patterns (best effort) and archives the raw rules for use with `sigma-cli`.

### Configuration

```ini
[sigma]
SIGMA_RULES_URL=https://github.com/SigmaHQ/sigma
```

### Workflow

**On Staging:**
```bash
./intel/sigma/sigma-manager.sh sigma_sync
./intel/sigma/sigma-manager.sh sigma_to_yara
```

**On Air-Gapped Host:**
```bash
./intel/sigma/sigma-manager.sh sigma_install
```

Raw Sigma rules are archived at:
```
/opt/CAPEv2/data/sigma/
```

Converted YARA placeholders at:
```
/opt/CAPEv2/data/sigma/converted-yara.yar
```

> **Note**: Sigma-to-YARA conversion is heuristic. Review `converted-yara.yar` before production use. For full Sigma support, install `sigma-cli` and `sigmac` to convert rules to Elastic/SPL queries for your SIEM.

---

## 4. Unified Driver

Run all intel sync/install in one command:

```bash
# Staging: download everything
./intel/intel-driver.sh intel_sync_all

# Air-gapped: deploy everything
./intel/intel-driver.sh intel_install_all
```

Each sub-command is wrapped in `|| true` so one source failure doesn't block the others.

---

## 5. Automation in CI

The `ci/pipeline.yml` automatically runs `intel_sync_all` during the staging phase when MISP/YARA/Sigma config is present, ensuring every bundle includes the latest threat intelligence.