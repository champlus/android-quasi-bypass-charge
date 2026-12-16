#!/system/bin/sh
# Android Quasi-Bypass Charge v3.0 — Magisk / KernelSU / APatch installer hook

ui_print "- Installing Android Quasi-Bypass Charge v3.0"

# Seed default config if not already present (preserves user edits on upgrade)
if [ ! -f /data/adb/charge_limit.conf ] && [ -f "$MODPATH/charge_limit.conf.example" ]; then
    cp "$MODPATH/charge_limit.conf.example" /data/adb/charge_limit.conf
    chmod 644 /data/adb/charge_limit.conf
    ui_print "- Created default config at /data/adb/charge_limit.conf"
else
    ui_print "- Keeping existing /data/adb/charge_limit.conf"
fi

# Probe default Qualcomm sysfs nodes
for node in \
    /sys/class/qcom-battery/input_suspend \
    /sys/class/power_supply/usb/input_current_limit \
    /sys/class/power_supply/battery/capacity \
    /sys/class/power_supply/battery/voltage_now \
    /sys/class/power_supply/battery/current_now; do
    if [ -e "$node" ]; then
        ui_print "  [OK] $node"
    else
        ui_print "  [WARN] Missing $node (override in /data/adb/charge_limit.conf)"
    fi
done

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
