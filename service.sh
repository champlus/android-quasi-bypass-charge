#!/system/bin/sh
# Magisk/KernelSU/APatch module service.sh: v3.0 adaptive quasi-bypass + debounced voltage failsafe

MODDIR="${0%/*}"
CONF="/data/adb/charge_limit.conf"
LOG="/data/adb/charge_limit.log"
PIDFILE="/dev/quasi_bypass_charge.pid"
SUSPEND_NODE="/sys/class/qcom-battery/input_suspend"
ICL_NODE="/sys/class/power_supply/usb/input_current_limit"
ICL_MAX_NODE="/sys/class/power_supply/usb/current_max"
CAP_NODE="/sys/class/power_supply/battery/capacity"
TEMP_NODE="/sys/class/power_supply/battery/temp"
VOLT_NODE="/sys/class/power_supply/battery/voltage_now"
CUR_NODE="/sys/class/power_supply/battery/current_now"

log_msg() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$LOG"
    if [ -f "$LOG" ] && [ "$(wc -l < "$LOG")" -gt 6500 ]; then
        tail -n 5500 "$LOG" > "${LOG}.tmp" && mv "${LOG}.tmp" "$LOG"
    fi
}

median3() {
    a="$1"; b="$2"; c="$3"
    if [ "$a" -gt "$b" ]; then t="$a"; a="$b"; b="$t"; fi
    if [ "$b" -gt "$c" ]; then t="$b"; b="$c"; c="$t"; fi
    if [ "$a" -gt "$b" ]; then t="$a"; a="$b"; b="$t"; fi
    echo "$b"
}

# Read 3 voltage & current samples 1s apart, set MED_VOLT and MED_CURR
sample_vc() {
    v1="$(cat "$VOLT_NODE" 2>/dev/null)"; c1="$(cat "$CUR_NODE" 2>/dev/null)"
    sleep 1
    v2="$(cat "$VOLT_NODE" 2>/dev/null)"; c2="$(cat "$CUR_NODE" 2>/dev/null)"
    sleep 1
    v3="$(cat "$VOLT_NODE" 2>/dev/null)"; c3="$(cat "$CUR_NODE" 2>/dev/null)"
    [ -z "$v1" ] && v1=3950000; [ -z "$v2" ] && v2="$v1"; [ -z "$v3" ] && v3="$v2"
    [ -z "$c1" ] && c1=0;       [ -z "$c2" ] && c2="$c1"; [ -z "$c3" ] && c3="$c2"
    MED_VOLT="$(median3 "$v1" "$v2" "$v3")"
    MED_CURR="$(median3 "$c1" "$c2" "$c3")"
}

restore_normal_icl() {
    MAX_ICL="$(cat "$ICL_MAX_NODE" 2>/dev/null)"
    [ -z "$MAX_ICL" ] || [ "$MAX_ICL" -le 0 ] 2>/dev/null && MAX_ICL=500000
    CUR_ICL="$(cat "$ICL_NODE" 2>/dev/null)"
    [ "$CUR_ICL" != "$MAX_ICL" ] && echo "$MAX_ICL" > "$ICL_NODE" 2>/dev/null
}

daemon_loop() {
    while [ "$(getprop sys.boot_completed)" != "1" ]; do
        sleep 5
    done
    sleep 3

    STOP_CAP=75
    BYPASS_HIGH=70
    BYPASS_LOW=60
    RESUME_CAP=55
    STOP_VOLT=4120000
    RESUME_VOLT_HIGH=4020000
    LOW_VOLT=3800000
    RESUME_VOLT_LOW=3980000
    CAP_CHG_GATE_VOLT=3950000
    CAP_PAUSE_GATE_VOLT=3900000
    BYPASS_ICL_INIT=100000
    BYPASS_ICL_MIN=75000
    BYPASS_ICL_MAX=350000
    BYPASS_ICL_STEP=25000
    BYPASS_DEADBAND=25000
    MAX_TEMP=420
    RESUME_TEMP=380
    POLL_INTERVAL=30

    MODE=""
    VOLT_LOCK=""
    HI_V_STREAK=0
    LO_V_STREAK=0
    TARGET_ICL="$BYPASS_ICL_INIT"
    WAS_DISABLED=0

    log_msg "Module daemon v3.0 started (MODDIR=$MODDIR)"

    while true; do
        [ -f "$CONF" ] && . "$CONF"

        if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ]; then
            if [ "$WAS_DISABLED" = "0" ]; then
                echo 0 > "$SUSPEND_NODE" 2>/dev/null
                restore_normal_icl
                MODE=""
                VOLT_LOCK=""
                HI_V_STREAK=0
                LO_V_STREAK=0
                TARGET_ICL="$BYPASS_ICL_INIT"
                WAS_DISABLED=1
                log_msg "Module disabled in Magisk -> restored normal charging"
            fi
            sleep "$POLL_INTERVAL"
            continue
        elif [ "$WAS_DISABLED" = "1" ]; then
            WAS_DISABLED=0
            MODE=""
            VOLT_LOCK=""
            HI_V_STREAK=0
            LO_V_STREAK=0
            TARGET_ICL="$BYPASS_ICL_INIT"
            log_msg "Module re-enabled in Magisk -> resuming v3.0 protection"
        fi

        if [ ! -e "$SUSPEND_NODE" ] || [ ! -e "$CAP_NODE" ]; then
            sleep 30
            continue
        fi

        sample_vc
        VOLT="$MED_VOLT"
        CURR="$MED_CURR"
        CAP="$(cat "$CAP_NODE" 2>/dev/null)"
        TEMP="$(cat "$TEMP_NODE" 2>/dev/null)"
        [ -z "$CAP" ] && sleep "$POLL_INTERVAL" && continue
        [ -z "$TEMP" ] && TEMP=250

        # 2-cycle debounce counters for physical voltage thresholds
        if [ "$VOLT" -ge "$STOP_VOLT" ]; then
            HI_V_STREAK=$((HI_V_STREAK + 1))
        else
            HI_V_STREAK=0
        fi
        if [ "$VOLT" -le "$LOW_VOLT" ]; then
            LO_V_STREAK=$((LO_V_STREAK + 1))
        else
            LO_V_STREAK=0
        fi

        NEW_MODE="$MODE"
        REASON=""

        if [ -z "$MODE" ]; then
            if [ "$TEMP" -ge "$MAX_TEMP" ]; then
                NEW_MODE="PAUSE"; REASON="init over-temp (${TEMP}/10 C)"
            elif [ "$VOLT" -ge "$STOP_VOLT" ]; then
                NEW_MODE="PAUSE"; VOLT_LOCK="HIGH"; REASON="init high-volt (${VOLT}uV >= ${STOP_VOLT}uV)"
            elif [ "$CAP" -ge "$STOP_CAP" ] && [ "$VOLT" -gt "$CAP_PAUSE_GATE_VOLT" ]; then
                NEW_MODE="PAUSE"; REASON="init cap ${CAP}% >= ${STOP_CAP}%"
            elif [ "$VOLT" -le "$LOW_VOLT" ]; then
                NEW_MODE="CHARGE"; VOLT_LOCK="LOW"; REASON="init low-volt (${VOLT}uV <= ${LOW_VOLT}uV)"
            elif [ "$CAP" -le "$RESUME_CAP" ] && [ "$VOLT" -lt "$CAP_CHG_GATE_VOLT" ]; then
                NEW_MODE="CHARGE"; REASON="init cap ${CAP}% <= ${RESUME_CAP}%"
            else
                NEW_MODE="BYPASS"; REASON="init cap ${CAP}% volt ${VOLT}uV in bypass window"
            fi
        else
            # 1. Hard physical cutoffs always win
            if [ "$TEMP" -ge "$MAX_TEMP" ]; then
                NEW_MODE="PAUSE"; VOLT_LOCK=""; REASON="over-temp (${TEMP}/10 C)"
            elif [ "$HI_V_STREAK" -ge 2 ]; then
                NEW_MODE="PAUSE"; VOLT_LOCK="HIGH"; REASON="high-volt failsafe 2x (${VOLT}uV >= ${STOP_VOLT}uV)"
            elif [ "$LO_V_STREAK" -ge 2 ] && [ "$TEMP" -le "$RESUME_TEMP" ]; then
                NEW_MODE="CHARGE"; VOLT_LOCK="LOW"; REASON="low-volt failsafe 2x (${VOLT}uV <= ${LOW_VOLT}uV)"
            # 2. Hysteresis-locked voltage modes
            elif [ "$VOLT_LOCK" = "HIGH" ]; then
                if [ "$TEMP" -le "$RESUME_TEMP" ] && [ "$VOLT" -le "$RESUME_VOLT_HIGH" ]; then
                    VOLT_LOCK=""
                    NEW_MODE="BYPASS"
                    REASON="high-volt lock cleared (${VOLT}uV <= ${RESUME_VOLT_HIGH}uV)"
                fi
            elif [ "$VOLT_LOCK" = "LOW" ]; then
                if [ "$VOLT" -ge "$RESUME_VOLT_LOW" ]; then
                    VOLT_LOCK=""
                    NEW_MODE="BYPASS"
                    REASON="low-volt lock cleared (${VOLT}uV >= ${RESUME_VOLT_LOW}uV)"
                fi
            # 3. Normal percentage-driven transitions (cross-gated by voltage)
            else
                if [ "$CAP" -ge "$STOP_CAP" ] && [ "$VOLT" -gt "$CAP_PAUSE_GATE_VOLT" ]; then
                    NEW_MODE="PAUSE"; REASON="cap ${CAP}% >= ${STOP_CAP}% (volt ${VOLT}uV > gate)"
                elif [ "$MODE" = "PAUSE" ] && [ "$TEMP" -le "$RESUME_TEMP" ] && [ "$VOLT" -le "$RESUME_VOLT_HIGH" ]; then
                    if [ "$CAP" -le "$RESUME_CAP" ] && [ "$VOLT" -lt "$CAP_CHG_GATE_VOLT" ]; then
                        NEW_MODE="CHARGE"; REASON="cap ${CAP}% <= ${RESUME_CAP}% & temp/volt OK"
                    elif [ "$CAP" -le "$BYPASS_HIGH" ] || [ "$VOLT" -le "$CAP_PAUSE_GATE_VOLT" ]; then
                        NEW_MODE="BYPASS"; REASON="cap ${CAP}% volt ${VOLT}uV back to bypass"
                    fi
                elif [ "$MODE" = "CHARGE" ]; then
                    if [ "$VOLT" -ge "$RESUME_VOLT_HIGH" ]; then
                        NEW_MODE="BYPASS"; REASON="volt ${VOLT}uV >= ${RESUME_VOLT_HIGH}uV (drift guard)"
                    elif [ "$CAP" -ge "$BYPASS_LOW" ] && [ "$VOLT" -ge "$RESUME_VOLT_LOW" ]; then
                        NEW_MODE="BYPASS"; REASON="cap ${CAP}% >= ${BYPASS_LOW}% & volt ${VOLT}uV OK"
                    fi
                elif [ "$MODE" = "BYPASS" ]; then
                    if [ "$CAP" -le "$RESUME_CAP" ] && [ "$VOLT" -lt "$CAP_CHG_GATE_VOLT" ]; then
                        NEW_MODE="CHARGE"; REASON="cap ${CAP}% <= ${RESUME_CAP}% (volt ${VOLT}uV < gate)"
                    fi
                fi
            fi
        fi

        JUST_ENTERED_BYPASS=0
        if [ "$NEW_MODE" != "$MODE" ]; then
            MODE="$NEW_MODE"
            if [ "$MODE" = "BYPASS" ]; then
                TARGET_ICL="$BYPASS_ICL_INIT"
                JUST_ENTERED_BYPASS=1
            fi
            log_msg "MODE -> $MODE ($REASON, volt=${VOLT}uV, curr=${CURR}uA, icl=${TARGET_ICL}uA, lock=${VOLT_LOCK:-none})"
        fi

        # Adaptive closed-loop ICL tuning in BYPASS mode
        if [ "$MODE" = "BYPASS" ] && [ "$JUST_ENTERED_BYPASS" = "0" ]; then
            OLD_ICL="$TARGET_ICL"
            NEG_DB=$((0 - BYPASS_DEADBAND))
            if [ "$CURR" -gt "$BYPASS_DEADBAND" ]; then
                TARGET_ICL=$((TARGET_ICL + BYPASS_ICL_STEP))
                [ "$TARGET_ICL" -gt "$BYPASS_ICL_MAX" ] && TARGET_ICL="$BYPASS_ICL_MAX"
            elif [ "$CURR" -lt "$NEG_DB" ]; then
                TARGET_ICL=$((TARGET_ICL - BYPASS_ICL_STEP))
                [ "$TARGET_ICL" -lt "$BYPASS_ICL_MIN" ] && TARGET_ICL="$BYPASS_ICL_MIN"
            fi
            if [ "$TARGET_ICL" != "$OLD_ICL" ]; then
                log_msg "BYPASS tune ICL: ${OLD_ICL}uA -> ${TARGET_ICL}uA (cap=${CAP}%, volt=${VOLT}uV, curr=${CURR}uA)"
            fi
        fi

        # Periodic enforcement every cycle (guards against USB reset / ADSP override)
        case "$MODE" in
            PAUSE)
                [ "$(cat "$SUSPEND_NODE" 2>/dev/null)" != "1" ] && echo 1 > "$SUSPEND_NODE" 2>/dev/null
                ;;
            BYPASS)
                [ "$(cat "$SUSPEND_NODE" 2>/dev/null)" != "0" ] && echo 0 > "$SUSPEND_NODE" 2>/dev/null
                [ "$(cat "$ICL_NODE" 2>/dev/null)" != "$TARGET_ICL" ] && echo "$TARGET_ICL" > "$ICL_NODE" 2>/dev/null
                ;;
            CHARGE)
                [ "$(cat "$SUSPEND_NODE" 2>/dev/null)" != "0" ] && echo 0 > "$SUSPEND_NODE" 2>/dev/null
                restore_normal_icl
                ;;
        esac

        sleep "$POLL_INTERVAL"
    done
}

if [ -f "$PIDFILE" ]; then
    OLD_PID="$(cat "$PIDFILE" 2>/dev/null)"
    [ -n "$OLD_PID" ] && kill -9 "$OLD_PID" 2>/dev/null
fi

daemon_loop </dev/null >/dev/null 2>&1 &
echo "$!" > "$PIDFILE"
