#!/system/bin/sh
CONF="/data/adb/charge_limit.conf"
SUSPEND_NODE="/sys/class/qcom-battery/input_suspend"
ICL_NODE="/sys/class/power_supply/usb/input_current_limit"
ICL_MAX_NODE="/sys/class/power_supply/usb/current_max"
[ -f "$CONF" ] && . "$CONF"

echo 0 > "$SUSPEND_NODE" 2>/dev/null
MAX_ICL="$(cat "$ICL_MAX_NODE" 2>/dev/null)"
[ -z "$MAX_ICL" ] || [ "$MAX_ICL" -le 0 ] 2>/dev/null && MAX_ICL=2000000
echo "$MAX_ICL" > "$ICL_NODE" 2>/dev/null

if [ -f /dev/quasi_bypass_charge.pid ]; then
    kill "$(cat /dev/quasi_bypass_charge.pid 2>/dev/null)" 2>/dev/null
    rm -f /dev/quasi_bypass_charge.pid
fi
