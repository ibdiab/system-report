#!/usr/bin/bash
# Purpose: Creates a system information report and sends the output to a file for analysis

# --- Settings ----------------------------------------------------------------
WIDTH=78               # report width in columns

# --- Look & feel -------------------------------------------------------------
# Rules use Unicode line characters when the locale supports UTF-8, plain ASCII otherwise.
if [[ ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} =~ [Uu][Tt][Ff]-?8 ]]; then
    THICK='━'; THIN='─'
else
    THICK='='; THIN='-'
fi

# Colors start empty so the report file stays plain text. Nothing in this
# script calls enable_color; it is here for when you add terminal output.
BOLD='' DIM='' RED='' GREEN='' YELLOW='' RESET=''
enable_color() {
    BOLD=$'\e[1m'; DIM=$'\e[2m'; RESET=$'\e[0m'
    RED=$'\e[31m'; GREEN=$'\e[32m'; YELLOW=$'\e[33m'
}

# --- Formatting helpers ------------------------------------------------------
rule() {                  # rule CHAR COUNT -> CHAR repeated COUNT times
    local i out=''
    for (( i = 0; i < $2; i++ )); do out+=$1; done
    printf '%s' "$out"
}

banner() {                # banner "TITLE" -> title between two heavy rules
    local bar
    bar=$(rule "$THICK" "$WIDTH")
    printf '%s\n %s%s%s\n%s\n' "$bar" "$BOLD" "$1" "$RESET" "$bar"
}

section() {               # section "TITLE" -> title, time collected (right), thin rule
    local title=$1 stamp
    stamp=$(date +'%H:%M:%S')
    printf '\n %s%s%s%*s\n' "$BOLD" "$title" "$RESET" $(( WIDTH - ${#title} - 1 )) "$stamp"
    printf ' %s\n' "$(rule "$THIN" $(( WIDTH - 1 )))"
}

kv() {                    # kv "Label" "value" -> aligned label/value row
    printf '  %s%-14s%s %s\n' "$DIM" "$1" "$RESET" "$2"
}

block() {                 # block "Label" "content" -> sub-heading with indented content
    printf '\n  %s%s%s\n' "$BOLD" "$1" "$RESET"
    if [[ -n $2 ]]; then
        printf '%s\n' "$2" | sed '/./s/^/    /'
    else
        printf '    (none)\n'
    fi
}

# Create reports directory if it doesn't exist
mkdir -p reports || { echo "Failed to create reports directory!"; exit 1; }

# Timestamp report file
timestamp=$(date +'%Y-%m-%d_%H-%M-%S')
outfile="reports/systemreport_$timestamp.txt"

{
	banner "SYSTEM REPORT"
	echo

	# Print date
	report_date=$(date +'%A %B %d, %Y (%I:%M %p)')
	kv "Report Date" "$report_date"

	# Linux system info
	section "SYSTEM INFO"
	echo
	kernel=$(uname -rv)
	distro=$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Unknown}")
	cpu_model=$(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2 | sed 's/^ //')
	arch=$(uname -m)
	cpu_cores=$(nproc 2>/dev/null)
	hostname=$(hostname)
	process_count=$(ps -ef | wc -l)
	if command -v systemctl >/dev/null 2>&1; then
	services=$(systemctl list-units --type=service --state=running --no-legend)
else
	services="systemctl not available (non-systemd system?)"
fi
	if command -v journalctl >/dev/null 2>&1; then
	failedlogins=$(journalctl -q --no-pager -g '(?i)failed password|authentication failure|failed (su|login)\b' 2>/dev/null | tail -n 10)
	[ -z "$failedlogins" ] && failedlogins="None found (or insufficient permissions to read logs)"
else
	failedlogins="journalctl not available on this system"
fi

	kv "Kernel"        "$kernel"
	kv "Distro"        "$distro"
	kv "CPU Model"     "$cpu_model"
	kv "Architecture"  "$arch"
	kv "CPU Cores"     "$cpu_cores"
	kv "Hostname"      "$hostname"
	kv "Process Count" "$process_count"
	block "Active Services" "$services"
	block "Failed Login Attempts" "$failedlogins"

	# Network info
	section "NETWORK INFO"

	ipaddress=$(ip -4 address show | grep inet)
	iproute=$(ip route show)
	if command -v ss >/dev/null 2>&1; then
	connections=$(ss -tulnp 2>/dev/null)
else
	connections="ss not installed"
fi
	if command -v curl >/dev/null 2>&1; then
	publicip=$(curl -s --max-time 5 ifconfig.me)
	[ -z "$publicip" ] && publicip="Unavailable (no internet or request timed out)"
else
	publicip="curl not installed"
fi

	block "IP Addresses" "$ipaddress"
	block "Routing Table" "$iproute"
	block "Active Network Connections" "$connections"
	block "Public IP Address" "$publicip"

	# System Utilization Info
	section "SYSTEM UTILIZATION INFO"

	ram=$(free -h)
	uptime=$(uptime)
	cpu=$(ps -eo pid,comm,%cpu,%mem --sort=-%cpu | grep -v "ps " | head -n 20)
	disk=$(df -h)
	loadavg=$(uptime | awk -F'load average:' '{ print $2 }')
	swap=$(free -h | grep Swap)

	block "RAM Utilization" "$ram"
	block "System Uptime" "$uptime"
	block "CPU Utilization" "$cpu"
	block "Disk Usage" "$disk"
	block "Load Average" "$loadavg"
	block "Swap Usage" "$swap"

	# PCIe / GPU Info
	section "PCIE / GPU INFO"

	if command -v lspci >/dev/null 2>&1; then
		pcie_devices=$(lspci)
		gpu_devices=$(lspci | grep -iE 'vga|3d|display')
		gpu_kernel_driver=$(lspci -k | grep -iE -A3 'vga|3d|display' | grep -i 'kernel driver in use' | sed 's/^\s*//')
	else
		pcie_devices="lspci not installed (install pciutils)"
		gpu_devices="lspci not installed (install pciutils)"
		gpu_kernel_driver="lspci not installed (install pciutils)"
	fi

	if command -v nvidia-smi >/dev/null 2>&1; then
		nvidia_driver=$(nvidia-smi --query-gpu=name,driver_version,vbios_version --format=csv,noheader 2>/dev/null)
		[ -z "$nvidia_driver" ] && nvidia_driver="nvidia-smi present but returned no data (driver not loaded?)"
	else
		nvidia_driver="nvidia-smi not found (no NVIDIA proprietary driver, or not installed)"
	fi

	amd_driver=""
	if command -v rocm-smi >/dev/null 2>&1; then
		amd_driver=$(rocm-smi --showdriverversion 2>/dev/null)
	fi
	[ -z "$amd_driver" ] && amd_driver="rocm-smi not found (no AMD ROCm driver, or not installed)"

	block "All PCIe Devices" "$pcie_devices"
	block "GPU Device(s)" "$gpu_devices"
	block "GPU Kernel Driver In Use" "$gpu_kernel_driver"
	block "NVIDIA Driver Info (nvidia-smi)" "$nvidia_driver"
	block "AMD ROCm Driver Info (rocm-smi)" "$amd_driver"

	# Footer
	echo
	rule "$THICK" "$WIDTH"; echo

} > "$outfile"

echo "System report has been saved to $outfile"
