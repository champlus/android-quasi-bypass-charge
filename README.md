# Android Quasi-Bypass Charge (`v3.0`)

面向长期 24/7 插电运行的高通 Android 设备的**自适应准旁路供电 & 三段式防过充** Magisk / KernelSU / APatch 模块。

> Adaptive quasi-bypass charging & 3-stage anti-overcharge Magisk/KernelSU/APatch module for rooted Qualcomm Android devices plugged in 24/7 (e.g., USB-tethered LTE/Wi-Fi modem for OpenWrt, home server, wall-mounted dashboard).

## 为什么做这个模块？

把闲置安卓手机长期插在路由器（例如 OpenWrt）上做 USB 网络共享或轻服务时，传统「到达上限就 `input_suspend=1` 断充、掉到下限再充」的方案有两个痛点：

1. **反复充放循环**：断充期间整机靠电池供电，电池在高低阈值之间持续循环，长期加速鼓包和老化。
2. **库仑计漂移**：长期不经历满放/满充，电量百分比（`capacity`）容易漂移失真；而如果只依赖百分比，可能在真实电压已偏高或偏低时误判。

本模块在 **高通 PMIC `input_current_limit`（USB 输入限流）** 的基础上实现了一套**闭环自适应「准旁路」**：在安全电量区间内，每 30 秒采样电池净电流中位数并动态微调 USB 限流，让 USB 输入功率刚好匹配整机实时负载，使电池长期维持在 **约 `0 mA` 净充放** 与 **~3.95V 浅充存储电压**；同时保留不会断开 USB 数据通信的 `input_suspend` 硬断充、双轮去抖物理电压硬兜底与温控保护。

## 核心特性

- **闭环自适应准旁路（`BYPASS`）**：
  - 在 `60%–70%` 区间内，按电池电流 3 点中位数（`sample_vc`）以 `25 mA` 步进动态调节 `/sys/class/power_supply/usb/input_current_limit`（默认 `75–350 mA`，死区 `±25 mA`）。
  - 无论息屏待机（~90 mA）还是亮屏/高流量（~250–350 mA），都能平滑跟踪负载，保持电池近 `0 mA` 净电流。
- **三段式状态机 + 物理电压硬兜底**：
  - `PAUSE`（硬断充）：`>= 75%`（且电压 `> 3.90V`）、或连续 2 轮电压 `>= 4.12V`、或温度 `>= 42.0℃` 时写 `input_suspend=1`（不断开 USB RNDIS/ADB 数据）。
  - `BYPASS`（准旁路）：默认稳态区间，维持低电流动态平衡。
  - `CHARGE`（补电）：`<= 55%`（且电压 `< 3.95V`）、或连续 2 轮电压 `<= 3.80V` 时恢复正常限流补电。
  - **防库仑计漂移**：百分比与物理电压交叉门控 + `VOLT_LOCK` 滞回锁死（高压锁需降至 `<= 4.02V` 才解锁，低压锁需升至 `>= 3.98V` 才解锁）。
- **抗干扰与热管理**：
  - 每周期重写限流/断充节点，防止 USB 重枚举或 ADSP 覆盖设置。
  - 支持在 Magisk/KernelSU 模块页**免重启热开关**（禁用后 30 秒内自动恢复正常充电，启用后自动恢复保护）。
  - 支持 `/data/adb/charge_limit.conf` **免重启热重载**，日志 `/data/adb/charge_limit.log` 自动轮转限容。

## 实测数据（Xiaomi Civi / `mona`，24/7 USB 共享至 OpenWrt）

连续 58+ 小时实际运行日志统计（全程 `BYPASS`，0 次异常切换，电池温度 `~28℃`）：

| 日期 | 电量区间 | 物理电压区间 | USB 限流 ICL（均值） | 模式切换 |
| :--- | :--- | :--- | :--- | :--- |
| Day 1 | `65%–69%` | `3.809V–4.120V` | `75–300 mA`（`139 mA`） | 仅启动前触发 1 次高压兜底，启动 `v3.0` 后稳定 `BYPASS` |
| Day 2 | `64%–66%` | `3.870V–4.076V` | `75–350 mA`（`155 mA`） | `0` 次 |
| Day 3 | `63%–64%` | `3.844V–4.042V` | `75–350 mA`（`136 mA`） | `0` 次 |

## 安装与打包

### 方式一：本地打包刷入（推荐）

```bash
git clone https://github.com/champlus/android-quasi-bypass-charge.git
cd android-quasi-bypass-charge
chmod +x build.sh
./build.sh
```

将生成的 `android-quasi-bypass-charge-v3.0.zip` 在 Magisk / KernelSU / APatch 中刷入并重启即可。安装时会自动检测默认高通 sysfs 节点，并在 `/data/adb/charge_limit.conf` 不存在时生成默认配置。

### 方式二：查看日志与运行状态

```bash
adb shell su -c "tail -n 30 /data/adb/charge_limit.log"
```

## 配置说明（`/data/adb/charge_limit.conf`）

完整参数模板见 [`charge_limit.conf.example`](charge_limit.conf.example)，修改后约 30 秒内自动生效，无需重启：

- **电量阈值**：`STOP_CAP=75`、`BYPASS_HIGH=70`、`BYPASS_LOW=60`、`RESUME_CAP=55`
- **电压硬兜底（uV）**：`STOP_VOLT=4120000`、`RESUME_VOLT_HIGH=4020000`、`LOW_VOLT=3800000`、`RESUME_VOLT_LOW=3980000`
- **准旁路限流（uA）**：`BYPASS_ICL_INIT=100000`、`BYPASS_ICL_MIN=75000`、`BYPASS_ICL_MAX=350000`、`BYPASS_ICL_STEP=25000`、`BYPASS_DEADBAND=25000`
- **温控（0.1℃）**：`MAX_TEMP=420`（42.0℃）、`RESUME_TEMP=380`（38.0℃）

## 其他高通机型适配

默认使用常见高通内核节点：

```sh
SUSPEND_NODE="/sys/class/qcom-battery/input_suspend"
ICL_NODE="/sys/class/power_supply/usb/input_current_limit"
ICL_MAX_NODE="/sys/class/power_supply/usb/current_max"
CAP_NODE="/sys/class/power_supply/battery/capacity"
TEMP_NODE="/sys/class/power_supply/battery/temp"
VOLT_NODE="/sys/class/power_supply/battery/voltage_now"
CUR_NODE="/sys/class/power_supply/battery/current_now"
```

如果你的机型断充节点在 `/sys/class/power_supply/battery/input_suspend` 或 `/sys/class/power_supply/battery/charging_enabled`，或电流方向符号相反，可直接在 `/data/adb/charge_limit.conf` 中覆盖对应节点路径。

> **注意**：`service.sh` 假定 `current_now > 0` 表示电池放电、`current_now < 0` 表示电池充电（高通常见约定）。适配新机型前请先用 `cat /sys/class/power_supply/battery/current_now` 确认充放电正负号。

## 卸载

在 Magisk / KernelSU / APatch 中卸载本模块并重启，`uninstall.sh` 会自动恢复 `input_suspend=0` 与默认 `input_current_limit` 并清理守护进程。

## License

[MIT](LICENSE)
