#!/bin/bash
# vdr-systeminfo.sh: external data collection script
# This file belongs to the VDR plugin systeminfo
#
# See the main source file 'systeminfo.c' for copyright information and
# how to reach the author.
#
# $Id$
#
# possible output formats:
# (blanks around tabs only for better reading)
# 1)   Name \t Value            displays Name and Value
# 2)   Name \t Value1 \t Value2 displays Name, Value1 and Value2
# 3)   Name \t total used       displays an additional progress bar (percentage) after the values
# 4)   s \t Name \t ...         defines a static value, this line is only requested during the first cycle
#
# special keywords (they are replaced by the plugin with the actual value):
#      CPU%    CPU usage in percent
#
# test with: systeminfo.sh [a|all]
# this iterates over all entries and prints the results
#

# --- Helper functions ---

load_os_release() {
	if [ -r /etc/os-release ]; then
		# shellcheck source=/dev/null
		. /etc/os-release
		return 0
	fi
	return 1
}

get_meminfo() {
	awk -v k1="$1:" -v k2="$2:" '$1==k1 {v1=$2*1024} $1==k2 {v2=$2*1024} END {print v1, v2}' /proc/meminfo \
		| xargs -n1 numfmt --to=iec-i --suffix=B \
		| paste -sd ' '
}

# --- Main logic ---

case "$1" in
	a|all)  # iterate over all entries for testing
		i=1
		while :; do
			RESULT=$("$0" "$i")
			[ -z "$RESULT" ] && break
			printf "%2d %s\n" "$i" "${RESULT#s$'\t'}"
			((i++))
		done
		;;

	1)	# distribution and release (static)
		load_os_release || PRETTY_NAME="missing file: /etc/os-release"
		printf 's\tDistribution:\t%s' "${PRETTY_NAME}"
		;;

	2)	# kernel version (static)
		printf 's\tLinux Kernel:\t%s' "$(uname -rm)"
		;;

	3)	# number of available OS updates (static)
		if load_os_release; then
			case "$ID" in
				debian|ubuntu)
					UPDATES="$(apt list --upgradable 2>/dev/null | grep -cv "^Listing...") available"
					;;
				opensuse-leap)
					UPDATES="$(zypper lu | grep -c "^v") available"
					;;
				fedora)
					UPDATES="$(dnf check-update -q | grep -c '^[a-zA-Z0-9]') available"
					;;
				endeavouros|arch)
					UPDATES="$(checkupdates 2>/dev/null | wc -l) available"
					;;
				*)
					UPDATES="unknown Distribution ID: $ID ($NAME $VERSION)"
					;;
			esac
		else
			UPDATES="missing file: /etc/os-release"
		fi
		printf 's\tOS Updates:\t%s' "${UPDATES}"
		;;

	4)	# hostname and IP (static)
		interface="enp3s0"
		hostname=$(hostname)
		dnsname=$(dnsdomainname)
		IP=$(ip a sh dev "$interface" | grep "inet " | cut -d' ' -f6)
		speed=$(cat "/sys/class/net/${interface}/speed" 2>/dev/null)
		printf 's\tHostname:\t%s.%s\tIPv4: %s  %s Mbit/s' \
			"${hostname:-<unknown>}" "${dnsname:-<unknown>}" "${IP:-N/A}" "${speed:-<unknown>}"
		;;

	5)	# uptime
		UPTIME=$(last -1 reboot | head -n 1 | tr -s " " | cut -d' ' -f5-)
		printf 'Uptime:\t%s' "${UPTIME}"
		;;

	6)	# CPU type (static)
		CPUTYPE=$(grep -m1 'model name' /proc/cpuinfo | cut -d':' -f2)
		printf 's\tCPU Type:\t%s' "${CPUTYPE}"
		;;

	7)	# current CPU frequency (all cores in one line)
		OUT=""
		for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq; do
			[ -r "$f" ] || continue
			read -r khz < "$f"
			OUT="${OUT:+$OUT }$((khz / 1000)) MHz"
		done
		printf 'CPU frequency:\t%s' "${OUT:-N/A}"
		;;

	8)	# CPU usage
		printf 'CPU time:\tCPU%%\n'
		;;

	9)	# Resolution (Wayland first, fallback to xrandr)
		RES=""
		if [ -n "$WAYLAND_DISPLAY" ] || [ "$XDG_SESSION_TYPE" = "wayland" ]; then
			if command -v wlr-randr >/dev/null 2>&1; then
				RES=$(wlr-randr 2>/dev/null | awk '/current/ {gsub(/Hz.*/, "", $0); print $1 " " $(NF-1) " Hz"; exit}')
			fi
		fi
		if [ -z "$RES" ] && command -v xrandr >/dev/null 2>&1; then
			LINE=$(DISPLAY=:0 xrandr 2>/dev/null | grep '\*')
			RES=$(awk '{print $1}' <<< "$LINE")
			HZ=$(grep -oE '[0-9]+\.[0-9]+\*' <<< "$LINE" | tr -d '*')
			[ -n "$RES" ] && RES="${RES}${HZ:+ $HZ Hz}"
		fi
		printf 's\tResolution:\t%s' "${RES:-N/A}"
		;;

	10)	# GPU frequency (auto-detect Nvidia vs. DRM fallback)
		GPU_CUR=""
		GPU_MAX=""
		if command -v nvidia-smi >/dev/null 2>&1 && GPU_RAW=$(nvidia-smi --query-gpu=clocks.gr,clocks.max.gr --format=csv,noheader,nounits 2>/dev/null) && [ -n "$GPU_RAW" ]; then
			IFS=',' read -r GPU_CUR GPU_MAX <<< "$(head -n 1 <<< "$GPU_RAW")"
			GPU_CUR="${GPU_CUR// /}"
			GPU_MAX="${GPU_MAX// /}"
		else
			GPU_CUR=$(cat /sys/class/drm/card?/gt_cur* 2>/dev/null | head -n 1)
			GPU_MAX=$(cat /sys/class/drm/card?/gt_max* 2>/dev/null | head -n 1)
		fi
		printf 'GPU frequency:\tcur: %s MHz\tmax: %s MHz' "${GPU_CUR:-N/A}" "${GPU_MAX:-N/A}"
		;;

	11)	# fan speeds
		FAN1=""
		FAN2=""
		while IFS= read -r line; do
			case "$line" in
				*RPM*)
					read -r -a fields <<< "$line"
					if [ -z "$FAN1" ]; then
						FAN1="${fields[1]}"
					else
						FAN2="${fields[1]}"
						break
					fi
					;;
			esac
		done < <(/usr/bin/sensors 2>/dev/null)
		printf 'Fans:\tFan1: %s rpm\tFan2: %s rpm' "${FAN1}" "${FAN2}"
		;;

	12)	# temperature of CPU and mainboard
		SENSORS=$(/usr/bin/sensors)
		CPU=$(grep -i 'Package id 0' <<< "$SENSORS" | tr -s ' ' | cut -d' ' -f4)
		MB=$(grep -i 'SYSTIN' <<< "$SENSORS" | tr -s ' ' | cut -d' ' -f2)
		printf 'Temperatures:\tCPU: %s\tMB: %s' "${CPU}" "${MB}"
		;;

	13)	# temperatures of SATA (SMART 194/190) and NVMe drives via smartctl (skip N/A)
		DRIVES_OUT=""
		for drive in /dev/sd? /dev/nvme?n?; do
			[ -e "$drive" ] || continue
			temp=""
			while IFS= read -r line; do
				case "$line" in
					*"194 Temperature_Celsius"*|*"190 Airflow_Temperature_Cel"*)
						read -r -a fields <<< "$line"
						temp="${fields[9]}"
						break
						;;
					Temperature:*)
						read -r -a fields <<< "$line"
						temp="${fields[1]}"
						break
						;;
				esac
			done < <(sudo smartctl -A "$drive" 2>/dev/null)

			[ -n "$temp" ] && DRIVES_OUT+=$'\t'"${drive}: ${temp}°C"
		done
		printf '%s' "${DRIVES_OUT:-$'\tNo drive temps'}"
		;;

	14)	# header (static)
		printf 's\t\ttotal / free'
		;;

	15)	# video disk usage
		VAR=$(df -h --output=size,avail /srv/vdr/video | awk 'NR==2 {print $1, $2}')
		printf 'Video Disk:\t%s' "${VAR}"
		;;

	16)	# memory usage
		printf 'Memory:\t%s' "$(get_meminfo MemTotal MemFree)"
		;;

	17)	# swap usage
		printf 'Swap:\t%s' "$(get_meminfo SwapTotal SwapFree)"
		;;
esac
