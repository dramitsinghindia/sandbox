#!/usr/bin/env python3
# =============================================================================
# cape-tui.py - Textual TUI Dashboard for CAPEv2 Air-Gapped Host
# Run on the air-gapped host to monitor status, VMs, tasks, and intel freshness.
# =============================================================================
"""
Textual TUI for CAPEv2 Air-Gapped Lab Monitoring

Features:
- Host health (CPU, RAM, Disk, Services)
- VM status (running, snapshots, IP)
- CAPE task queue (pending, running, completed)
- Threat intel freshness (MISP/YARA/Sigma last sync)
- Bundle version & deployment status
- Quick actions: start/stop VMs, reboot, rollback bundle
"""

from textual.app import App, ComposeResult
from textual.containers import Container, Horizontal, Vertical, ScrollableContainer
from textual.widgets import (
    Header, Footer, Static, DataTable, Button, Label, 
    ProgressBar, Sparkline, TabbedContent, TabPane, Log
)
from textual.reactive import reactive
from textual.timer import Timer
import subprocess
import json
import os
import time
from datetime import datetime
from pathlib import Path

# -----------------------------------------------------------------------------
# Data Collection (runs in background thread)
# -----------------------------------------------------------------------------
def run_cmd(cmd: str, timeout: int = 5) -> str:
    try:
        result = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout)
        return result.stdout.strip()
    except subprocess.TimeoutExpired:
        return "TIMEOUT"
    except Exception as e:
        return f"ERROR: {e}"

class SystemMonitor:
    """Collects system metrics for the TUI."""
    
    @staticmethod
    def get_host_info() -> dict:
        return {
            "hostname": run_cmd("hostname"),
            "uptime": run_cmd("uptime -p"),
            "kernel": run_cmd("uname -r"),
            "os": run_cmd("lsb_release -ds 2>/dev/null || cat /etc/os-release | grep PRETTY_NAME | cut -d= -f2 | tr -d '\"'"),
        }
    
    @staticmethod
    def get_resources() -> dict:
        cpu = run_cmd("top -bn1 | grep 'Cpu(s)' | awk '{print $2}' | cut -d% -f1")
        mem = run_cmd("free | awk '/Mem:/ {printf \"%.1f\", $3/$2*100}'")
        disk = run_cmd("df -h / | awk 'NR==2 {print $5}'")
        load = run_cmd("cat /proc/loadavg | cut -d' ' -f1-3")
        return {
            "cpu_percent": float(cpu) if cpu.replace('.','').isdigit() else 0,
            "mem_percent": float(mem) if mem.replace('.','').isdigit() else 0,
            "disk_percent": int(disk.replace('%','')) if disk.replace('%','').isdigit() else 0,
            "load_avg": load,
        }
    
    @staticmethod
    def get_services() -> list:
        services = ["libvirtd", "postgresql", "mongod", "cape", "cape-web", "inetsim-cape", "fakenet-cape"]
        result = []
        for svc in services:
            status = run_cmd(f"systemctl is-active {svc} 2>/dev/null || echo inactive")
            result.append({"name": svc, "status": status})
        return result
    
    @staticmethod
    def get_vms() -> list:
        output = run_cmd("virsh list --all --name")
        if not output:
            return []
        vms = []
        for name in output.splitlines():
            if not name:
                continue
            state = run_cmd(f"virsh domstate {name}")
            ip = run_cmd(f"virsh domifaddr {name} --source agent 2>/dev/null | awk '/ipv4/ {{print $4}}' | cut -d/ -f1 | head -1") or "N/A"
            vms.append({"name": name, "state": state, "ip": ip})
        return vms
    
    @staticmethod
    def get_bundle_info() -> dict:
        meta_dir = Path("/srv/capev2-bundles/.meta")
        current_link = Path("/srv/capev2-bundle")
        
        current = "None"
        if current_link.is_symlink():
            current = current_link.resolve().name
        
        bundles = []
        if meta_dir.exists():
            for meta_file in sorted(meta_dir.glob("*.json"), reverse=True):
                try:
                    with open(meta_file) as f:
                        data = json.load(f)
                        data["is_current"] = (data["version"] == current)
                        bundles.append(data)
                except:
                    pass
        
        return {"current": current, "bundles": bundles}
    
    @staticmethod
    def get_intel_freshness() -> dict:
        intel_dir = Path("/opt/CAPEv2/data/intel")
        result = {}
        for src in ["misp", "yara", "sigma"]:
            p = intel_dir / src
            if p.exists():
                mtime = max((f.stat().st_mtime for f in p.rglob("*") if f.is_file()), default=0)
                age_days = (time.time() - mtime) / 86400
                result[src] = {"age_days": round(age_days, 1), "status": "fresh" if age_days < 7 else "stale"}
            else:
                result[src] = {"age_days": None, "status": "missing"}
        return result


# -----------------------------------------------------------------------------
# TUI Widgets
# -----------------------------------------------------------------------------
class MetricCard(Static):
    """A card showing a single metric with label and value."""
    def __init__(self, label: str, value: str = "", unit: str = "", **kwargs):
        super().__init__(**kwargs)
        self.label = label
        self.value = value
        self.unit = unit
    
    def compose(self) -> ComposeResult:
        yield Label(self.label, classes="metric-label")
        yield Label(f"{self.value}{self.unit}", classes="metric-value")
    
    def update_value(self, value: str):
        self.value = value
        self.query_one(".metric-value").update(f"{value}{self.unit}")


class ServiceStatus(Static):
    """Shows a service with colored status indicator."""
    def __init__(self, name: str, status: str = "unknown", **kwargs):
        super().__init__(**kwargs)
        self.name = name
        self.status = status
    
    def compose(self) -> ComposeResult:
        yield Label(f"{self.name}: ", classes="service-name")
        yield Label(self.status, classes=f"service-status status-{self.status}")


# -----------------------------------------------------------------------------
# Main App
# -----------------------------------------------------------------------------
class CapeTUI(App):
    """CAPEv2 Air-Gap Lab TUI Dashboard."""
    
    CSS = """
    Screen { background: #1a1b26; }
    
    .metric-label { color: #7aa2f7; text-style: bold; }
    .metric-value { color: #c0caf5; text-style: bold; font-size: 2; }
    
    .service-name { color: #a9b1d6; }
    .service-status { text-style: bold; padding: 0 1; }
    .status-active { color: #9ece6a; background: #1a2a1a; }
    .status-inactive { color: #f7768e; background: #2a1a1a; }
    .status-failed { color: #f7768e; background: #2a1a1a; text-style: blink; }
    .status-unknown { color: #e0af68; background: #2a2a1a; }
    
    DataTable { background: #16161e; color: #c0caf5; }
    DataTable > .datatable--header { background: #24283b; color: #7aa2f7; text-style: bold; }
    DataTable > .datatable--cursor { background: #3d59a1; }
    
    .panel { border: solid #292e42; padding: 1; margin: 1; }
    .panel-title { color: #7aa2f7; text-style: bold; margin-bottom: 1; }
    
    .stale { color: #f7768e; }
    .fresh { color: #9ece6a; }
    .missing { color: #e0af68; }
    
    Button { margin: 1; }
    Button.-primary { background: #7aa2f7; color: #1a1b26; }
    """
    
    BINDINGS = [
        ("r", "refresh", "Refresh"),
        ("q", "quit", "Quit"),
        ("b", "bundle_menu", "Bundle"),
        ("v", "vm_menu", "VMs"),
    ]
    
    def __init__(self):
        super().__init__()
        self.monitor = SystemMonitor()
        self.refresh_timer: Timer | None = None
    
    def compose(self) -> ComposeResult:
        yield Header(show_clock=True)
        
        with TabbedContent(initial="overview"):
            # Overview Tab
            with TabPane("Overview", id="overview"):
                with Horizontal():
                    with Vertical(classes="panel"):
                        yield Label("System Resources", classes="panel-title")
                        with Horizontal(id="metrics"):
                            yield MetricCard("CPU", "0", "%", id="cpu")
                            yield MetricCard("RAM", "0", "%", id="ram")
                            yield MetricCard("Disk", "0", "%", id="disk")
                            yield MetricCard("Load", "0.00", "", id="load")
                    
                    with Vertical(classes="panel"):
                        yield Label("Host Info", classes="panel-title")
                        yield Static(id="host-info")
            
            # Services Tab
            with TabPane("Services", id="services"):
                with Vertical(classes="panel"):
                    yield Label("System Services", classes="panel-title")
                    yield Static(id="services-list")
            
            # VMs Tab
            with TabPane("VMs", id="vms"):
                with Vertical(classes="panel"):
                    yield Label("Virtual Machines", classes="panel-title")
                    yield DataTable(id="vm-table")
                    with Horizontal():
                        yield Button("Start Selected", id="vm-start", variant="success")
                        yield Button("Stop Selected", id="vm-stop", variant="error")
                        yield Button("Snapshot", id="vm-snap", variant="primary")
            
            # Tasks Tab
            with TabPane("Tasks", id="tasks"):
                with Vertical(classes="panel"):
                    yield Label("CAPE Analysis Tasks", classes="panel-title")
                    yield DataTable(id="task-table")
            
            # Intel Tab
            with TabPane("Intel", id="intel"):
                with Vertical(classes="panel"):
                    yield Label("Threat Intelligence Freshness", classes="panel-title")
                    yield Static(id="intel-status")
                    yield Button("Sync Intel (requires staging)", id="intel-sync", variant="primary")
            
            # Bundle Tab
            with TabPane("Bundle", id="bundle"):
                with Vertical(classes="panel"):
                    yield Label("Bundle Management", classes="panel-title")
                    yield DataTable(id="bundle-table")
                    with Horizontal():
                        yield Button("Rollback", id="bundle-rollback", variant="warning")
                        yield Button("Verify Current", id="bundle-verify", variant="primary")
        
        yield Footer()
    
    def on_mount(self) -> None:
        self.setup_tables()
        self.refresh_data()
        self.refresh_timer = self.set_interval(10, self.refresh_data)
    
    def setup_tables(self) -> None:
        vm_table = self.query_one("#vm-table", DataTable)
        vm_table.add_columns("Name", "State", "IP", "Actions")
        
        task_table = self.query_one("#task-table", DataTable)
        task_table.add_columns("ID", "Sample", "Status", "Started", "Duration")
        
        bundle_table = self.query_one("#bundle-table", DataTable)
        bundle_table.add_columns("Version", "Created", "Distro", "Hypervisor", "Current", "SHA256")
    
    def refresh_data(self) -> None:
        # Host info
        info = self.monitor.get_host_info()
        self.query_one("#host-info", Static).update(
            f"Host: {info['hostname']}\nOS: {info['os']}\nKernel: {info['kernel']}\nUptime: {info['uptime']}"
        )
        
        # Resources
        res = self.monitor.get_resources()
        self.query_one("#cpu", MetricCard).update_value(f"{res['cpu_percent']:.1f}")
        self.query_one("#ram", MetricCard).update_value(f"{res['mem_percent']:.1f}")
        self.query_one("#disk", MetricCard).update_value(f"{res['disk_percent']}")
        self.query_one("#load", MetricCard).update_value(res['load_avg'])
        
        # Services
        services_html = ""
        for svc in self.monitor.get_services():
            status_class = f"status-{svc['status']}"
            services_html += f'<span class="service-name">{svc["name"]}:</span> <span class="service-status {status_class}">{svc["status"]}</span>\n'
        self.query_one("#services-list", Static).update(services_html)
        
        # VMs
        vm_table = self.query_one("#vm-table", DataTable)
        vm_table.clear()
        for vm in self.monitor.get_vms():
            vm_table.add_row(vm["name"], vm["state"], vm["ip"], "▶/■/⟳")
        
        # Intel
        intel = self.monitor.get_intel_freshness()
        intel_html = ""
        for src, data in intel.items():
            status_class = data["status"]
            age = f"{data['age_days']} days" if data['age_days'] is not None else "N/A"
            intel_html += f'{src.upper()}: <span class="{status_class}">{data["status"].upper()}</span> (age: {age})\n'
        self.query_one("#intel-status", Static).update(intel_html)
        
        # Bundles
        bundle_data = self.monitor.get_bundle_info()
        bundle_table = self.query_one("#bundle-table", DataTable)
        bundle_table.clear()
        for b in bundle_data["bundles"]:
            current_marker = "✓" if b["is_current"] else ""
            sha = b["sha256"][:16] + "..."
            bundle_table.add_row(b["version"], b["created"][:10], b["distro"], b["hypervisor"], current_marker, sha)
    
    def action_refresh(self) -> None:
        self.refresh_data()
        self.notify("Refreshed", severity="information")
    
    def on_button_pressed(self, event: Button.Pressed) -> None:
        btn_id = event.button.id
        if btn_id == "bundle-rollback":
            self.run_command("bundle-manager rollback")
        elif btn_id == "bundle-verify":
            self.run_command("bundle-manager verify")
        elif btn_id == "intel-sync":
            self.notify("Intel sync must be run on staging host", severity="warning")
        else:
            self.notify(f"Action: {btn_id}", severity="information")
    
    def run_command(self, cmd: str) -> None:
        """Run a command and show output in a log."""
        try:
            result = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=30)
            output = result.stdout or result.stderr
            self.notify(output[:200], severity="information" if result.returncode == 0 else "error")
        except Exception as e:
            self.notify(f"Error: {e}", severity="error")


def main():
    app = CapeTUI()
    app.run()


if __name__ == "__main__":
    main()