#!/usr/bin/env bash
# =============================================================================
# distro driver interface - REQUIRED FUNCTIONS
# Each distro driver (debian.sh, rhel.sh) MUST implement these functions.
# =============================================================================

# -----------------------------------------------------------------------------
# Package Management
# -----------------------------------------------------------------------------
# pkg_update()                      # refresh package cache
# pkg_install(packages...)          # install packages (non-interactive)
# pkg_install_local(path...)        # install local .deb/.rpm files
# pkg_download(packages...)         # download packages without installing (for staging)
# pkg_list_installed() -> stdout    # newline-separated "pkg=version"
# pkg_repack(pkg) -> 0/1            # rebuild package from installed files (for staging)
# pkg_create_repo(dir)              # create local repo in dir (Packages.gz / repodata)
# pkg_disable_online_sources()      # move/disable online repos (for offline host)

# -----------------------------------------------------------------------------
# Service Management
# -----------------------------------------------------------------------------
# svc_enable_now(service)           # enable + start
# svc_disable_now(service)          # disable + stop
# svc_exists(service) -> 0/1        # check if unit file exists
# svc_map_logical_to_system(logical) -> system_name
#   # e.g., "libvirt" -> "libvirtd" (debian) or "libvirtd" (rhel)
#   #       "postgresql" -> "postgresql" (both)
#   #       "mongo" -> "mongod" (debian) or "mongod" (rhel)

# -----------------------------------------------------------------------------
# System Configuration
# -----------------------------------------------------------------------------
# sys_configure_tcpdump()           # setcap, group, apparmor
# sys_configure_libvirt(user)       # add user to groups, start libvirtd
# sys_configure_firewall()          # disable/configure for isolated net
# sys_configure_selinux()           # permissive/disabled (RHEL), noop (Debian)
# sys_configure_apparmor()          # reload profiles (Debian), noop (RHEL)

# -----------------------------------------------------------------------------
# Network
# -----------------------------------------------------------------------------
# net_create_isolated(name, bridge, ip, netmask)  # create libvirt network / equivalent
# net_start(name)
# net_autostart(name)

# -----------------------------------------------------------------------------
# Database
# -----------------------------------------------------------------------------
# db_setup_postgresql(user, pass, name)  # create role + database
# db_setup_mongodb()                     # start service, no auth by default

# -----------------------------------------------------------------------------
# Python / Virtualenv
# -----------------------------------------------------------------------------
# py_ensure_version(version) -> 0/1   # check python3.x exists
# py_create_venv(path, python_bin)    # create venv
# py_install_wheels(venv, wheel_dir)  # pip install --no-index --find-links
# py_detect_pkg_manager(cape_dir) -> poetry|uv

# -----------------------------------------------------------------------------
# Overlay / Filesystem
# -----------------------------------------------------------------------------
# overlay_paths() -> "path1 path2..."  # paths to scan for overlay (e.g., "/usr /etc /opt")
# overlay_exclude_regex() -> regex     # egrep -v pattern for overlay exclusion

# -----------------------------------------------------------------------------
# Staging Helpers
# -----------------------------------------------------------------------------
# staging_keep_debs()                  # configure apt/dnf to keep downloaded packages
# staging_install_helpers()            # install git, curl, build tools, dpkg-repack/createrepo_c

# -----------------------------------------------------------------------------
# Distro Identification
# -----------------------------------------------------------------------------
# distro_id() -> "debian"|"rhel"
# distro_version() -> "12"|"9" etc.
# distro_codename() -> "bookworm"|"" (empty for RHEL)