# 工程约定

开始任务前读取 [README.md](README.md)，核对当前成果、未完成项和用户授权，并遵守上级工作区规范。

- 本工程与现役 `rf_awg_eth_v1`、既有发布和 `47DR-AWG-Scope` 隔离，不修改这些参考路径。
- 当前只允许本机离线工作。测试 UDP 仅使用 `127.0.0.1`，不连接 PC1、SSH、JTAG 或 hw_server。
- `rtl/stream_top.sv` 由 `scripts/generate_stream_top.py` 生成，网络副本由 `scripts/stage_network.py` 建立，修改生成逻辑后重新生成并运行相关测试。
- 多位跨时钟域配置和状态使用整组握手，数据使用异步 FIFO，不通过扩大时序例外掩盖错误。
- Vivado 限制最多 8 线程、2 个构建任务，后台进程使用 BelowNormal 优先级。
- 修改后保留实际日志。区分软件模型、RTL 仿真、组件布局布线、整机签核和实板测量。
- 新发布包只写入 `01_board_release/v3_0_stream`，整机签核未通过时不得放入可被误认为正式固件的替代 bit/ELF。
