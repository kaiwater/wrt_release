#!/bin/sh
# First-boot Wi-Fi defaults for Xiaomi AX6000 (qualcommax/ipq50xx).
#
# The AX6000 has two radios: the internal 2.4 GHz radio and a PCIe QCN9074
# 5 GHz radio.  Enumerate by band instead of by index so a DTS/ath11k
# reordering does not put the 5 GHz settings on the 2.4 GHz radio.
#
# Country and SSID/key are only written when the interface has no encryption
# yet, so an upgrade keeps the user's existing Wi-Fi configuration.

WIFI_COUNTRY="${WIFI_COUNTRY:-CN}"
WIFI_PASSWORD="${WIFI_PASSWORD:-kaiwater/wrt_release}"

board_name=$(cat /tmp/sysinfo/board_name 2>/dev/null)
[ "$board_name" = "xiaomi,ax6000" ] || exit 0

configure_radio() {
	local radio=$1
	local band=$2
	local ssid=$3
	local channel=$4
	local htmode=$5
	local txpower=$6
	local country="$WIFI_COUNTRY"
	local now_encryption
	local now_channel

	# CN does not permit 6 GHz; use the world domain if a 6 GHz radio appears.
	[ "$band" = "6g" ] && country='00'

	now_encryption=$(uci -q get "wireless.default_radio${radio}.encryption")
	now_channel=$(uci -q get "wireless.radio${radio}.channel")

	uci -q set "wireless.radio${radio}.country=${country}"
	uci -q set "wireless.radio${radio}.disabled='0'"

	if [ -z "$now_channel" ] || [ "$now_channel" = "auto" ]; then
		uci -q set "wireless.radio${radio}.channel=${channel}"
	fi
	[ -n "$(uci -q get "wireless.radio${radio}.htmode")" ] ||
		uci -q set "wireless.radio${radio}.htmode=${htmode}"
	[ -n "$(uci -q get "wireless.radio${radio}.txpower")" ] ||
		uci -q set "wireless.radio${radio}.txpower=${txpower}"
	[ -n "$(uci -q get "wireless.radio${radio}.cell_density")" ] ||
		uci -q set "wireless.radio${radio}.cell_density='0'"

	if [ -z "$now_encryption" ] || [ "$now_encryption" = "none" ]; then
		uci -q batch <<EOF
set wireless.default_radio${radio}.ssid='${ssid}'
set wireless.default_radio${radio}.encryption='psk2+ccmp'
set wireless.default_radio${radio}.key='${WIFI_PASSWORD}'
set wireless.default_radio${radio}.ieee80211k='1'
set wireless.default_radio${radio}.time_advertisement='2'
set wireless.default_radio${radio}.time_zone='CST-8'
set wireless.default_radio${radio}.bss_transition='1'
EOF
	fi
}

radio=0
five_g=0
six_g=0
found=0
while [ "$radio" -lt 4 ]; do
	band=$(uci -q get "wireless.radio${radio}.band")
	case "$band" in
	2g)
		found=$((found + 1))
		configure_radio "$radio" 2g 'AX6000' 1 HT20 20
		;;
	5g)
		found=$((found + 1))
		five_g=$((five_g + 1))
		if [ "$five_g" -eq 1 ]; then
			configure_radio "$radio" 5g 'AX6000_5G' 149 HE80 20
		else
			configure_radio "$radio" 5g 'AX6000_5G2' 36 HE80 20
		fi
		;;
	6g)
		found=$((found + 1))
		six_g=$((six_g + 1))
		configure_radio "$radio" 6g "AX6000_6G${six_g}" auto HE160 20
		;;
	esac
	radio=$((radio + 1))
done

# If the default wireless config has no band hints yet, fall back to the
# AX6000 ordering: radio0 = 2.4 GHz, radio1 = QCN9074 5 GHz.
if [ "$found" -eq 0 ]; then
	configure_radio 0 2g 'AX6000' 1 HT20 20
	configure_radio 1 5g 'AX6000_5G' 149 HE80 20
fi

uci -q commit wireless
exit 0
