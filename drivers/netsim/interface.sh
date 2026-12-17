#!/usr/bin/env bash
# =============================================================================
# netsim driver interface - REQUIRED FUNCTIONS
# =============================================================================

# netsim_configure(config)           # config: associative array with keys:
#   route: inetsim|fakenet|drop|none
#   host_ip: IP address
#   interface: network interface/bridge
#   enabled: yes|no
# netsim_start()
# netsim_stop()
# netsim_status() -> 0/1
# netsim_logs()                      # tail logs