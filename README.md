# Android Quasi-Bypass Charge

A Magisk / KernelSU / APatch module that approximates bypass charging on rooted Qualcomm Android devices by dynamically tuning USB `input_current_limit` (ICL) to keep net battery current near `0 mA`.

## How It Works

Instead of repeatedly cutting and resuming charge between high/low SoC thresholds, the daemon runs a 3-mode state machine every 30s (using 3-sample median filtering on battery voltage and current):

- **`BYPASS` (60%–70%)**: Closed-loop adjusts `input_current_limit` (`75–350 mA`, `25 mA` steps, `±25 mA` deadband) so USB input matches real-time system draw (~`0 mA` net battery current).
- **`PAUSE` (hard cutoff)**: Sets `input_suspend=1` on `>= 75%` (voltage-gated), 2x consecutive `>= 4.12 V`, or `>= 42.0 °C`.
- **`CHARGE` (top-up)**: Restores normal ICL on `<= 55%` (voltage-gated) or 2x consecutive `<= 3.80 V`.

Physical voltage failsafes use hysteresis locks (`4.02 V` high / `3.98 V` low) to guard against fuel-gauge drift.

## Install

Download `android-quasi-bypass-charge-v3.0.zip` from [Releases](https://github.com/champlus/android-quasi-bypass-charge/releases), or build locally:

```bash
./build.sh
```

Flash the zip in Magisk / KernelSU / APatch and reboot. Disabling or re-enabling the module in the manager takes effect within 30s without rebooting.

## Configuration

Config file: `/data/adb/charge_limit.conf` (hot-reloaded every cycle; see [`charge_limit.conf.example`](charge_limit.conf.example)).

Default Qualcomm sysfs nodes (overridable in `charge_limit.conf`):

```sh
SUSPEND_NODE="/sys/class/qcom-battery/input_suspend"
ICL_NODE="/sys/class/power_supply/usb/input_current_limit"
ICL_MAX_NODE="/sys/class/power_supply/usb/current_max"
CAP_NODE="/sys/class/power_supply/battery/capacity"
TEMP_NODE="/sys/class/power_supply/battery/temp"
VOLT_NODE="/sys/class/power_supply/battery/voltage_now"
CUR_NODE="/sys/class/power_supply/battery/current_now"
```

> Assumes Qualcomm convention: `current_now > 0` = discharging, `current_now < 0` = charging. Verify on your device before use.

## Logs & Uninstall

```bash
adb shell su -c "tail -n 30 /data/adb/charge_limit.log"
```

Uninstall from Magisk / KernelSU / APatch to automatically restore `input_suspend=0` and default `input_current_limit`.

## License

[MIT](LICENSE)
