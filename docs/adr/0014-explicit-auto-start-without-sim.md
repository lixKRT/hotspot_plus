# 无 SIM 开机自启必须显式启用

状态：已接受

ADR-0002 的默认策略保持不变：`AUTO_START` 默认关闭；启用后也只在读到 `LOADED` SIM 时启动。某些设备把热点用于本地访问，不依赖 SIM 数据，例如容器部署、局域网文件传输或离线演示。为了覆盖这类设备，新增 `AUTO_START_REQUIRE_SIM`，默认 `1`。

## 决策

- `AUTO_START=0` 时，无论 SIM 要求如何都不开机启动。
- `AUTO_START=1`、`AUTO_START_REQUIRE_SIM=1` 时，仅 `LOADED` SIM 启动。
- `AUTO_START=1`、`AUTO_START_REQUIRE_SIM=0` 时，无 SIM 也尝试启动。
- 热点已经开启时始终跳过，不为开机自启重启热点。
- 判断只做一次，不因 SIM 或接口后续变化而反复启动。
- 该设置通过 `hsp set`、`config --json`、WebUI 和 App 命令白名单暴露。

## 影响

默认行为和 ADR-0002 一致，不影响现有安装。显式关闭 SIM 要求后，无 SIM 设备在开机时会广播热点；这是用户可见的选择，不是安装器的隐式行为。`status` 必须继续记录决策、SIM 读取结果和启动结果，以便区分 `no_sim`、`start`、`already_on` 和失败。
