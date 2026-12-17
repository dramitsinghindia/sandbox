# Testing Guide

This document describes the testing strategy, how to run tests locally, and how to validate deployments in the CI/CD pipeline.

---

## 1. Test Pyramid

```
                    ┌─────────────┐
                    │   E2E       │  ← Full air-gap deployment (CI)
                    │  (Integration)│
               ┌────┴──────┴────┐
               │  Component    │  ← Driver tests, bundle verify
               │  (Integration)│
         ┌─────┴───────┴─────┐
         │      Unit         │  ← BATS (lib/core.sh, bundle.sh)
         │    (BATS)         │
    ┌────┴────────────┴────┐
    │   Static Analysis    │  ← ShellCheck (all .sh files)
    └──────────────────────┘
```

---

## 2. Static Analysis (ShellCheck)

### CI
Runs automatically in GitHub Actions (`lint-and-test` job) on every push.

### Local
```bash
# Install
sudo apt-get install shellcheck  # or: brew install shellcheck

# Run on all scripts
find . -name "*.sh" -not -path "*/.staging-state/*" -exec shellcheck {} +

# With project config (.shellcheckrc)
shellcheck stages/stage-online.sh
```

### Configuration
`.shellcheckrc` excludes:
- `SC1090` / `SC1091` — dynamic sourcing (drivers, config)

---

## 3. Unit Tests (BATS)

### Framework
**BATS** (Bash Automated Testing System) — tests pure Bash functions in isolation.

### CI
Runs in `lint-and-test` job: `bats tests/unit/test_core.sh`

### Local
```bash
# Install
sudo apt-get install bats  # or: brew install bats-core

# Run all unit tests
bats tests/unit/

# Run specific test file
bats tests/unit/test_core.sh

# Verbose
bats -t tests/unit/test_core.sh
```

### Adding Tests
Create `tests/unit/test_<module>.sh`:

```bash
#!/usr/bin/env bats
load '../../lib/core.sh'

@test "version_ge handles equal versions" {
  run version_ge "1.0.0" "1.0.0"
  [ "$status" -eq 0 ]
}

@test "version_ge detects newer" {
  run version_ge "2.0.0" "1.9.9"
  [ "$status" -eq 0 ]
}

@test "version_ge detects older" {
  run version_ge "1.0.0" "2.0.0"
  [ "$status" -eq 1 ]
}
```

### Current Coverage
| File | Tests |
|------|-------|
| `lib/core.sh` | `version_ge`, `load_main_config`, `ini_*` |

---

## 4. Component Tests

### Bundle Verification
```bash
# After staging collect
sha256sum -c /srv/capev2-bundle.tar.sha256

# Using bundle-manager
./tools/bundle-manager/bundle-manager.sh verify
```

### Driver Smoke Tests
```bash
# Test distro driver loads
source ./drivers/distro/ubuntu.sh
detect_distro  # should set DETECTED_ID=ubuntu

# Test hypervisor driver
source ./drivers/hypervisor/kvm.sh
hypervisor_check  # should return 0 if KVM available
```

### Intel Sync Test (staging only)
```bash
# Dry-run MISP (requires MISP_URL + API_KEY)
MISP_URL=https://test MISP_API_KEY=test ./intel/misp/misp-intel.sh misp_sync

# YARA sync (no auth needed)
./intel/yara/yara-manager.sh yara_sync
```

---

## 5. Integration Tests (CI)

### GitHub Actions Pipeline
The `build` job runs on self-hosted runners matching the matrix:

| Stage | Command | Validates |
|-------|---------|-----------|
| `prepare` | `stage-online.sh prepare` | Baseline snapshot |
| `install-kvm` | `stage-online.sh install-kvm` | Hypervisor install |
| `install-cape` | `stage-online.sh install-cape` | CAPE + Python + community |
| `collect` | `stage-online.sh collect` | Bundle creation + SBOM |
| `verify` | `sha256sum -c` | Bundle integrity |
| `acceptance` | `install-offline.sh host → vm` | Offline deployment |

### Matrix (ci/matrix.yaml)
```yaml
matrix:
  include:
    - distro: ubuntu-22.04
      hypervisor: kvm
      netsim: inetsim
      guests: standard
      labels: [self-hosted, ubuntu-22.04, kvm]
    - distro: rocky-9
      hypervisor: kvm
      netsim: inetsim
      guests: standard
      labels: [self-hosted, rocky-9, kvm]
    - distro: ubuntu-22.04
      hypervisor: esxi
      netsim: inetsim
      guests: standard
      labels: [self-hosted, ubuntu-22.04, esxi]
```

### Running Full Matrix Locally (requires runners)
```bash
# Trigger via GitHub CLI
gh workflow run "CAPEv2 Air-Gapped Build Matrix" \
  -f cape_ref=master \
  -f distro=all \
  -f hypervisor=all \
  -f dry_run=false
```

---

## 6. Deployment Validation (Air-Gapped Host)

### Pre-Flight Check
```bash
sudo ./tools/preflight.sh
# Checks: VT-x, RAM, disk, kernel modules, OS version, tools
```

### Post-Deployment Health Check
```bash
# 1. Services
systemctl status cape cape-web libvirtd postgresql mongod inetsim-cape

# 2. VMs
virsh list --all
virsh domstate win10

# 3. CAPE API
curl http://127.0.0.1:8000/api/tasks/list/

# 4. Intel freshness
ls -la /opt/CAPEv2/data/intel/

# 5. TUI dashboard
cape-tui
```

### Acceptance Test Script
Create `ci/test-acceptance.sh` (runs in CI after deployment):

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[+] Checking CAPE services..."
for svc in cape cape-web libvirtd postgresql; do
  systemctl is-active "$svc" || { echo "FAIL: $svc not active"; exit 1; }
done

echo "[+] Checking VMs..."
for vm in win10 ubuntu rocky; do
  virsh domstate "$vm" | grep -q running || { echo "FAIL: $vm not running"; exit 1; }
done

echo "[+] Checking CAPE API..."
curl -sf http://127.0.0.1:8000/api/tasks/list/ >/dev/null || { echo "FAIL: API unreachable"; exit 1; }

echo "[+] All checks passed!"
```

---

## 7. Test Fixtures

Location: `tests/fixtures/`

| Fixture | Purpose |
|---------|---------|
| `sample_test.py` | Harmless Python file for API smoke test |
| `eicar.txt` | EICAR test string for YARA/malware detection validation |

---

## 8. Continuous Testing Checklist

### On Every PR
- [ ] ShellCheck passes
- [ ] BATS unit tests pass
- [ ] No new shellcheck warnings introduced

### On Every Release
- [ ] Full matrix builds (ubuntu-22.04, rocky-9 × kvm, esxi)
- [ ] Bundle verification passes
- [ ] Acceptance tests pass on deployed host
- [ ] SBOM generated and valid
- [ ] GPG signature verifies (if signing enabled)

### Quarterly
- [ ] Update YARA/Sigma rules and re-test
- [ ] Rotate MISP test credentials
- [ ] Validate rollback procedure
- [ ] Review diagnostic collection on failure

---

## 9. Debugging Failed Tests

### ShellCheck False Positives
Add directive in script:
```bash
# shellcheck disable=SC2034  # unused variable (intentional)
```

### BATS Debugging
```bash
bats --verbose-run tests/unit/test_core.sh
# Or add `set -x` in test setup
```

### CI Logs
1. Go to Actions → failed workflow
2. Expand the failing step
3. Look for `FAIL:` or `ERROR:` prefixes
4. Download `capev2-diagnostics-*` artifact if available

---

## 10. Adding New Tests

1. **Unit**: Add `tests/unit/test_<module>.sh` with BATS
2. **Component**: Add test function to relevant driver
3. **Integration**: Extend `ci/test-acceptance.sh`
4. **Matrix**: Add entry to `ci/matrix.yaml` with runner labels

---

## 11. Test Commands Quick Reference

```bash
# Static analysis
shellcheck stages/stage-online.sh

# Unit tests
bats tests/unit/

# Bundle verify
./tools/bundle-manager/bundle-manager.sh verify

# Pre-flight
sudo ./tools/preflight.sh

# Full acceptance (on deployed host)
sudo ./ci/test-acceptance.sh

# Diagnostics (on failure)
sudo ./tools/diagnostics.sh
```