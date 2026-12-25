# 47DR 连续流式复数收发底座

本工程为第一期独立开发工程，使用 QSFP2 40GbE、2 GiB PL DDR4 和 RFDC 成对复数通路。现役工程、上位机和既有发布文件保持原位。开始修改前阅读 [工程约定](AGENTS.md)。

## 当前进展

本次 PC1 验收通过的最高双向连续档位为 **125 MS/s**。02 号板数字回环、零中频和 1 GHz 中频模拟电回环均连续运行 60.2 秒，板端错误、接收序号缺口和主机队列丢包均为零。250 MS/s 两次数字长测均丢点，500 MS/s 单向和双向均未达到目标。两板已恢复现役固件。

### 实板范围与固件

2026-12-25 在 PC1 上完成单板测试。按现场资料，两板的可编程逻辑侧 DDR4 均为两颗 D9TBK，32 位总线，容量 2 GiB。板号和版本沿用现场记录，02 号板由照片和回环接线对应，03 号板由两板排除法对应。芯片 DNA 用于确认板卡身份，不能读取电路板版本或颗粒丝印。

| 板卡 | USB 位置与 DNA 尾号 | PC1 光口及本地 IPv4 | 单写 / 单读（Gb/s） | 同时写 / 读（Gb/s） | 合计（Gb/s） |
| --- | --- | --- | --- | --- | --- |
| 03，V2.1 | USB(1) · `90E1C5` | 以太网 2 · `192.168.42.20` | 61.47 / 71.30 | 34.055 / 34.055 | 68.11 |
| 02，V2.2 | USB(7) · `10E345` | 以太网 3 · `192.168.42.10` | 未单测 | 34.054 / 34.054 | 68.11 |

[前期实板记录](reports/board_v2_live/stage1_ddr_and_smoke.json)中，两板校准均通过。双工自检分别写、读超过 25 GB，跨越完整地址空间，数据比较和 AXI 总线错误均为零。表中为有效载荷，合计按未舍入值计算。500 MS/s 的复数 16 位 I/Q 数据每方向需要 16 Gb/s，仅凭内存带宽不能判定整机可持续收发。

三版固件共享 v2 的可编程逻辑位流，标识均为 `0xD4B42026`。原版 `v3_1_stream` 查询了未启用的 ADC 数字路径 1，初始化失败。[v3_2_stream](../../01_board_release/v3_2_stream/SHA256SUMS.txt) 改为只访问 Tile 3 成对复数模式（C2C）的有效数字路径 0，随后跨 Tile 同步（MTS）返回 512。[v3_3_stream](../../01_board_release/v3_3_stream/SHA256SUMS.txt) 检查到 ADC 和 DAC 的 MTS 使能掩码均为 `0x1`，按单 Tile 3 模式启动，检查工作状态 15、数据时钟和 FIFO。两板均已就绪。此结果不覆盖跨 Tile 同步。

### PC1 与主机程序

- PC1 运行 Windows 10 专业版 19044，处理器为 i7-6700，4 核 8 线程，内存 16 GiB。显示适配器为 Radeon R7 200 和虚拟显示设备，未枚举到 NVIDIA 显卡。
- Intel XL710-Q2 两个光口驱动均为 1.26.80.0，MTU 9000，巨型帧 9014 B，收发缓冲各 512，启用收发流控、自适应中断调节和 8 队列接收端扩展（RSS）。UDP 收发套接字默认各 64 KiB，实测均可申请 64 MiB，未测绝对上限。
- [主机库](host/src/usrp47dr_stream.cpp) 默认对远端使用 Winsock 注册 I/O（RIO），本地回环默认走事件驱动路径。`U47_IO=event` 可指定后者，`U47_IO_TRACE=1` 打印实际路径和绑核状态。[压测工具](host/src/stream_bench.cpp) 按 64 位字检查计数器和伪随机序列，对适用的单音使用 AVX2 向量指令统计。更新后的程序位于本工程 `build/host/` 和 PC1 的 `G:\pkg\rf_usrp_stream_v2_test\build\host\`，包含 `stream_bench.exe`、`usrp47dr_stream.dll` 和运行依赖 `libwinpthread-1.dll`，与固件包分开。

[同板 5 秒对照](reports/board_v2_live/stage2a_host_optimized_probe.json)均在 02 号板的 256 位宽通路完成。下表为每秒已处理的复样点数，包含比对失败的数据。第三列是原事件驱动版本，第四列是 RIO 优化后仅固定库收发线程的结果，不能单独归因于某一处优化。

| 设定（MS/s） | 模式 | 原版（MS/s） | 优化后（MS/s） | 主机队列丢包数，原版 → 优化后 |
| --- | --- | ---: | ---: | ---: |
| 125 | 伪随机序列 | 99.61 | 125.00 | 58,134 → 0 |
| 250 | 计数器 | 120.18 | 250.00 | 204,000 → 0 |
| 250 | 单音 | 65.15 | 250.00 | 428,473 → 0 |
| 500 | 伪随机序列 | 107.67 | 340.77 | 310,224 → 0 |

500 MS/s 伪随机双向短测中，优化后仍有 4,496 次欠载、795,732,600 个接收样点缺口和 844,574,280 个错误字。340.77 MS/s 是接收处理速率，不能据此推断发送速率或零丢点能力。

### 02 号板连续流实测

[长测、单向测试及恢复原始记录](reports/board_v2_live/stage2b_formal_60s_and_restore.json)保留每次配置、每秒遥测、窗口末结果和停流后读数。所有测试均为宽模式，网络发送和接收线程分别固定在逻辑处理器 5、7，消费线程在 2。首次生产线程在 4，与发送线程共用物理核。最终版按系统拓扑选择 1，使四个线程分属四个物理核。单收不启动生产线程。

下表 U、O、S 分别为测量窗口内最后一份状态包中的欠载、溢出和序号错误计数。接收序号缺口按复样点计，应用队列丢包按包计，每包 2,040 个复样点。CPU 为全机 8 个逻辑处理器的秒级平均负载，含预充阶段。可用物理内存取每秒读数的最小值。各核均值和逐秒原值见记录。

| 数字计数器回环 | 时长（s） | 比对复样点 | U / O / S | 接收缺口 | 队列丢包 | 错误 64 位字 | CPU | 可用内存（GiB） |
| --- | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 125 MS/s 首次 | 60.20 | 7,524,996,960 | 0 / 0 / 0 | 0 | 0 | 0 | 43.92% | 11.033 |
| 125 MS/s 最终版 | 60.20 | 7,524,999,000 | 0 / 0 / 0 | 0 | 0 | 0 | 49.22% | 11.063 |
| 250 MS/s 首次 | 60.20 | 15,049,029,000 | 646,051 / 0 / 0 | 958,800 | 0 | 7,505,803,620 | 43.82% | 11.044 |
| 250 MS/s 最终版 | 60.20 | 14,968,398,000 | 0 / 0 / 0 | 4,328,880 | 37,914 | 0 | 46.38% | 11.051 |

125 MS/s 最终版每方向约 30.10 GB，相当于 2 GiB 环形存储器的 14.016 圈。250 MS/s 首次测试第 1 秒已出现欠载。更改绑核后，已收到的字全部正确，但数据不完整，两次均未通过，未进入该档模拟长测。

| 500 MS/s 单向 | 时长（s） | 有效速率（MS/s） | U / O / S | 接收缺口 | 队列丢包 | CPU | 可用内存（GiB） |
| --- | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| 单发首次 | 10.10 | 294.38 | 1,954,821 / 0 / 0 | — | 0 | 56.42% | 11.015 |
| 单发最终版 | 10.10 | 388.17 | 1,579,121 / 0 / 2 | — | 0 | 54.06% | 11.063 |
| 单收首次 | 10.10 | 422.03 | 0 / 0 / 0 | 787,089,120 | 0 | 35.01% | 11.013 |
| 单收最终版 | 10.10 | 413.80 | 0 / 0 / 0 | 870,257,880 | 0 | 33.74% | 11.060 |

单发按首个非零板端消费计数至窗口末的增量计算，单收按应用取出的样点数计算。单向和双向 500 MS/s 均未达到持续零丢点。测试可区分板端计数、主机接收缺口和应用队列丢包，不能把所有损失归到某个硬件部件。

### 125 MS/s 模拟电回环

02 号板保持 DAC6→ADC6、DAC7→ADC7 双线直连。零中频和 1 GHz 数字中频都沿用这组接线，未拆线验证单线模式。发送复单音 46.875 MHz（0.375 周/样点），数字峰值 8,192/32,768（−12.04 dBFS），两路 DAC 输出电流均为 19,993 µA。每档先检查 1.05 秒，取 I、Q 两分量绝对码的最大值，两次为 1,360 和 1,024，均低于满量程的 5%。与前期 4,987 µA、相同数字幅度的短测相比，稳态 SINAD 分别高约 10.5 和 13.0 dB。前期只分析部分数据块，两次统计窗口不同。

| 发送 / 接收 NCO（MHz） | 时长（s） | 全段复样点 | 稳态复样点 | 相邻对数 | 全段峰值码 | CPU | 可用内存（GiB） |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 / 0 | 60.20 | 7,525,027,560 | 7,524,896,488 | 7,524,896,487 | 1,368 | 51.55% | 11.065 |
| +1,000 / −1,000 | 60.20 | 7,525,015,320 | 7,524,884,248 | 7,524,884,247 | 1,020 | 44.30% | 11.067 |

| 中频 | 接收均方根（dBFS） | 稳态频率（周/样点） | 换算基带频率（MHz） | 稳态 SINAD（dB） | 稳态镜像抑制（dB） | 最大相位步进误差（rad） |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 Hz | −27.63 | 0.3749978640 | 46.874733 | 40.56 | 46.30 | 0.050050 |
| 1 GHz | −30.31 | 0.3749960342 | 46.874504 | 42.87 | 66.19 | 0.035488 |

两次全段 U、O、S、接收序号缺口及主机队列丢包均为零，停流后也未出现新增硬件错误。含起播瞬态的最大相位步进误差均为 π。稳态从 `sample_seq = 131072` 起算，跳过约 1.049 ms，不从每包重新起算。按首段实测旋转方向固定参考步进，两次均为正向。从第二个稳态样点起，每点与前一个样点比较，两次分别覆盖 3,688,674 和 3,688,668 个跨包位置，均经过 14 次完整 DDR 地址回绕，未观察到接近 π 的稳态跳变。

表中频率取相邻复样点共轭积之和的相角，按标称采样率换算，受镜像、直流及噪声相关性影响，不能用作独立频标校准结果。接收均方根以复样点模方均值和 32,768 为参考。信号与噪声及失真比（SINAD）按标称单音相干投影与总功率扣除该分量后的残差之比计算，镜像抑制比按正反频率的相干功率比计算。结果限于同板电回环，未验证空口、跨板同步或宽带频响。

### 现役恢复与校验

模拟测试结束后，收发 NCO 均归零，两路 DAC 输出电流均为 19,993 µA，流控制字为零。两块板的 USB JTAG 序列号相同，逐次仅隔离另一块板的 MI_00 接口，核对芯片 DNA 后调用 PC1 原版 `program_v21_mbox.tcl`，加载结束立即重新启用被隔离的接口。使用易失性加载，未写 Flash，未操作 COM4、COM8 或修改网卡配置。

02 号板初次查询超时，使用原有 `recover_optical.ps1 -Mode Restart` 仅重启以太网 3。03 号板未重启光口。最终以 UDP 9100 分别绑定以太网 2（索引 9，`.20`）和以太网 3（索引 18，`.10`），两板首次查询均返回 `BUILD_ID=0xD4B12026`、`ps_ready=1`、`running=0`、`fault=0`。两个 XL710 光口均为 Up 40 Gbps，两个 FT4232H MI_00 均为 OK。共板任务 `FPGA_BoardShare_v2` 仍在运行，原服务进程监听 4749 端口，未做业务发射测试。

[现役基线](reports/baseline_verification.json)的 25,686 个文件与原清单完全一致。流式发布包单独核验，`v3_0_stream` 至 `v3_3_stream` 各自清单的 31、30、30、30 个文件全部匹配，无缺失或额外文件。主机库本地通过 24 项原生检查，最终版在 RIO 模式下通过 32 项 Python 测试，覆盖正反向单音、起播反相和跨包 π 跳变。

## 历史离线构建

Vivado 2025.2 已完成 v2 整机综合、布局布线和[离线签核](reports/system/metrics.txt)。[顶层设计](rtl/stream_top.sv)的构建标识为 `0xD4B42026`。[v1](../../01_board_release/v3_0_stream/SHA256SUMS.txt) 和 [v2](../../01_board_release/v3_1_stream/SHA256SUMS.txt) 两版 XSA 内嵌的位流和 `psu_init.tcl` 分别与各自的独立文件一致。下表保留实板修正前的 v2 离线结果。

### v2 离线回归与纯综合

| 检查对象 | `v2` 当前结果 | 证据 |
| --- | --- | --- |
| C/C++ 动态库及压测工具 | 事件驱动 Winsock，默认端口 9102。窄、宽模式默认分别限速 18.5、24 Gb/s，编译无警告 | [动态库](build/host/usrp47dr_stream.dll)、[压测工具](build/host/stream_bench.exe) |
| C/C++ 原生测试 | 24 项通过（含 ABI `0x00010000` 结构体大小与偏移静态断言） | [测试源码](host/tests/test_native.cpp) |
| Python 控制、流式与负例测试 | 31 项通过，覆盖版本识别、信用间隔、限速回环、中途停供及欠速检测 | [控制测试](host/tests/test_control.py)、[流式测试](host/tests/test_stream_host.py) |
| PS 初始化与 NCO/DSA 邮箱固件 | Vitis 2025.2 基于最终布线 XSA 重建 Cortex-A53 裸机板级支持包（BSP）和 ELF，未上板验证 | [编译脚本](scripts/build_firmware.ps1)、[主程序](software/src/main.c) |
| 完整 RTL 仿真回归 | 21 项通过，含控制与数据通路串联、40 Gb/s 背靠背巨型帧和共享 DDR4 总线。原环形缓冲、自检的 AXI 流水线效率分别为 93.898%、93.913% | [回归脚本](scripts/run_rtl_tests.py)、[仿真摘要](reports/rtl_v2/rtl_test_summary.log) |
| Vivado 内存态纯综合（`v1` → `v2`） | 综合 WNS `+0.016 ns` → `+0.427 ns`（312.5 MHz 主域 `+0.427 ns`、300.12 MHz DDR 域 `+0.548 ns`、62.5 MHz DAC/ADC 域 `+13.178/+12.785 ns` 且逻辑级数 26～27 级降至 7～9 级）；DSP `525` → `3`，BRAM `163.5` → `144.5`；`DCIRST-1` `26` → `0`，`DPIP/DPOP` `365` → `0`，`LUTAR-1` `14` → `6`（用户逻辑为 0），豁免后 `Critical CDC` 为 `0` | [纯综合对比摘要](reports/synth_v2/v1_vs_v2_synth_summary.json)、[纯综合时序](reports/synth_v2/timing_synth.rpt)、[纯综合方法学](reports/synth_v2/methodology_synth.rpt)、[纯综合 DRC](reports/synth_v2/drc_synth.rpt)、[纯综合 CDC](reports/synth_v2/cdc_synth.rpt) |

上表的内存态纯综合检查中，最差保持时间裕量（WHS）为 −0.489 ns，仍有 273 个无时钟端点和 277 个内部未约束端点。方法学报告的 265 条 TIMING-17 均位于 DDR4 校准逻辑，另有 1 条 TIMING-54 涉及光口管理时钟的约束范围。本次完整构建的[工程模式综合结果](reports/system/timing_synth.rpt)为 WNS +0.197 ns、WHS −0.489 ns。下文单列布线后的时序与约束覆盖结果。

[串联仿真](reports/rtl_v2/tb_stream_system_flow_xsim.log)直接使用生成顶层的控制、端点、缓冲、数据通路和信用回传连接。单收启动后等待 576 μs，HELLO 前采样计数和溢出均为零。建立会话后连续接收 16 包，期间丢弃 1 个误发的 TX_DATA 包，STOP 正常生效。单发和数字双工各发送 224 包，分别逐拍核对 56,115 和 56,176 个 DAC 数据字，双工核对 220 个完整回传包。停流前预留 4 包，避免测试源主动断供。两种模式各收到 72 个信用包，欠载、溢出和序号错误均为零。单发时模拟 ADC 单边有效和配对故障，发送未中断。

[宽网口仿真](reports/rtl_v2/tb_stream_mac256_line_xsim.log)按 40 Gb/s 连续输入 96 帧，每帧 UDP 负载 8,192 B。测试源不等待下游就绪，帧间隔计入前导码、帧校验序列和最小帧间隙。128 KiB 接收 FIFO 无溢出，输出的帧数、元数据、数据和末拍全部匹配。另在四时钟域仿真中以 500 MS/s 连续接收 2,000 包，4,080,000 个复数样点全部匹配。

[主机限速测试](reports/python_tests_v2.log)每档核对 32,768 个 UDP 满长包，只回传信用。窄、宽模式默认速率分别测得 96.533、92.551 MS/s。窄模式限速 1.28 Gb/s 时，按包长和收包时间折算为 1.2765 Gb/s。宽模式设置 36 Gb/s 和仅信用驱动时，分别测得 96.335、96.920 MS/s。设置值表示上限。

[本机单音回送](reports/host_v2/echo_throughput.log)逐包返回全部样点，每 16 包更新信用，主机目标缓冲为 1 MiB。窄、宽模式各测 3 秒，分别达到 69.824、71.076 MS/s，均无序号缺口和主机队列丢包。原模拟端把 64 MiB 样点容量直接用作套接字容量，满窗口时出现序号缺口。给协议头和报文元数据预留空间后，[逐包与每 16 包回信用的对照测试](reports/host_v2/echo_window_checked.log)在 1、32、63、64 MiB 四档窗口下均未再出现缺口。

[协议模拟器长测](reports/host_v2/summary.json)另用计数器、伪随机序列、单音各生成 60 秒后排空，分别核对 512,823,360、514,147,320、517,321,560 个样点。缺包、乱序和欠载负例均按预期检出。测试只经过本机 UDP，未验证网卡和板上 500 MS/s 实时收发。

### `v1` 已签核发布记录（对应 `01_board_release/v3_0_stream`）

`v1` 完整系统已完成 Vivado 2025.2 综合、布局布线和离线签核，PS 初始化固件已使用 `v1` 最终路由 XSA 在 Vitis 2025.2 中编译。签核采用 9 处精确定点的 RFDC 厂商 IP 跨时钟域（CDC）豁免。

| 检查对象 | `v1` 签核结果 | 证据 |
| --- | --- | --- |
| C/C++ 动态库及压测工具 | 编译通过 | [构建日志](reports/host_build.log) |
| C/C++ 单元测试 | 18 项通过 | [测试日志](reports/native_test.log) |
| Python 模型、NumPy 接口和控制客户端 | 19 项通过 | [测试日志](reports/python_tests.log) |
| UDP 控制客户端 | 3 项本机测试通过，已包含在上述 Python 19 项中 | [测试日志](reports/control_client_test.log) |
| MATLAB 接口 | 20 块、40,800 样点逐点一致 | [测试日志](reports/matlab_test.log) |
| 软件协议模拟器长测 | 计数器、伪随机序列、单音各连续生产 60 秒后排空 | [结构化结果](reports/host/summary.json) |
| 完整 RTL 回归 | 18 项通过 | [回归日志](reports/rtl_test_summary.log) |
| DDR 控制器独立组件 | 已完成布局布线，范围仅限 DDR 组件 | [组件指标](reports/ddr_component/metrics.txt) |
| 完整系统 Vivado 签核 | WNS +0.004 ns、WHS +0.010 ns、WPWS +0.039 ns，DRC Error 0，豁免后 Critical CDC 0 | [整机指标](reports/archive_v1_signed/metrics.txt) |
| Vitis PS 初始化固件 | 最终路由 XSA 对应的 BSP 和 ELF 编译通过 | [构建日志](reports/firmware_build_console.log) |
| 现役文件 SHA-256 核对 | 25,686 个文件全部一致 | [核对结果](../../01_board_release/v3_0_stream/reports/baseline_verification.json) |

发布文件见 [v3_0_stream 发布说明](../../01_board_release/v3_0_stream/README.md)，包含完整系统位流、XSA、ELF、初始化及恢复脚本、签核报告和 SHA-256 清单。已独立核对清单中的 31 个文件，XSA 内嵌位流及 PS 初始化脚本与独立文件一致。新系统及五种旧版恢复目标的 `-check-only` 均通过，全程未打开硬件连接，见 [脚本检查日志](reports/programmer_test.log)。电脑端使用 [动态库](build/host/usrp47dr_stream.dll)、[C/C++ 头文件](host/include/usrp47dr_stream.h)、[Python 封装](host/python/usrp47dr.py)、[MATLAB 封装](host/matlab/Usr47drStream.m)、[协议模拟器](host/python/protocol_simulator.py) 和 [压测工具](build/host/stream_bench.exe)。

软件长测的正常计数器、伪随机序列、单音分别比较 509,765,400、508,206,840、509,628,720 个复数样点，比较错误、主机队列丢包、接收序号缺口和 U/O/S 告警均为零。1 MiB 软件环形缓冲分别跨越 1,944、1,938、1,944 圈。缺包测试得到 11 个序号事件和 11,220 个错误 64 位字，乱序测试得到 22 个序号事件和 11,220 个错误 64 位字，均与注入数量一致。另用有节拍的模拟器验证连续测量区间内零错误，并故意降低生产速率，确认工具会因欠载、样点错误和 U 标志返回失败。欠载在间歇恢复后会重新计数，次数随本机调度变化，不能预设为一次。这些结果证明本机协议与软件路径的行为，未验证真实网卡、DDR4 带宽或射频性能。

单音软件检查得到 SINAD 约 82.65 dB、最大相邻样点相位步进误差 0.000077470 rad。这是固定点软件波形及浮点分析算法的结果，不能用于声明 RFDC、模拟链路或无线链路性能。

RTL 回归覆盖环形地址回绕、突发抖动、下游暂停接收、缺包与乱序、补零与停流、欠载及整包溢出恢复、半带参考模型、I/Q 配对、控制邮箱、流控状态包和两种 MAC 数据通路。`tb_stream_axi_ring` 用 4 KiB 环验证 32 圈回绕及满缓冲阻塞 16 拍后的恢复，共比较 32,768 个样点。`tb_stream_axi_ring_capacity` 使用实际 31 位地址宽度，将空环指针置于 2 GiB 地址空间末尾 4 KiB，再用稀疏行为存储器验证跨界 AXI 地址和 32,768 个样点。该测试不遍历完整 2 GiB 存储，也不验证 MIG 校准。四时钟域集成测试 `tb_stream_fabric` 覆盖缺包和乱序，逐点比较 32,640 个样点，小环回绕 15 圈。

## 目录与入口

| 目录 | 内容 |
| --- | --- |
| `rtl/` | 数据通路、DDR4 环形缓冲、自检、流控、半带滤波和顶层 |
| `rtl/eth/` | 本工程独立的网络协议栈及 AMD MAC 封装 |
| `constraints/` | DDR4、QSFP2、板载参考钟与 SYSREF 约束 |
| `reference/system/` | 本地只读参考工程的 BD 结构副本 |
| `ip/` | 本工程 IP 配置，生成路径限定在本工程内 |
| `sim/` | 自检式 xsim 测试台 |
| `host/` | C ABI、C++ 实现、Python/MATLAB 接口、模拟器和测试 |
| `software/` | 新 PS 初始化与通用邮箱源码 |
| `scripts/` | 源码生成、构建、测试与现役文件校验入口 |
| `build/` | 可追溯构建产物、IP 生成物及可复用缓存 |
| `reports/` | 实际日志、结构化结果和签核报告 |

## 数据通路与时钟

`v2` 的 `start` 只允许建立会话。启用接收时，主机须在 UDP 9102 发送 HELLO，端点确认会话后，接收链才开始计入样点。双工还须等发送缓冲达到起播水位。单收时端点丢弃 TX_DATA，仍接收 STOP。单发时关闭 ADC 配对，屏蔽配对故障引起的停流，保留链路失锁保护。

TX 依次经过 UDP 9102、报文与序号检查、异步 FIFO、DDR4 环形缓冲、预充起播、补零及 4 级对称流水半带插值，送入 RFDC；停流或非有效拍期间 DAC 数据端强制输出零值。`v2` 中 DDR4 使用 31 位字节地址、256 位 AXI 数据、最多 8 笔在途读写（环形缓冲最大 64 beat 突发、DDR 自检最大 128 beat 突发，硬件自动按 4 KiB 与 2 GiB 边界切分），环形地址空间为 2 GiB，起播水位默认 64 MiB。上电复位串联 `DCIRESET` 锁定信号并同步寄存后驱动 MIG 复位。

RX 从 RFDC 的独立 I/Q 输出开始，先按顺序配对，再经过 4 级流水半带抽取，经异步 FIFO 送入 312.5 MHz Ethernet 时钟域内约 1 MiB 的整包 URAM 缓冲（`CASCADE_HEIGHT=4`），主动发回已建立会话的主机。RX 数据不访问 PL DDR4。缓冲满时按整包丢弃，样点时间轴继续前进并计数。I/Q 配对队列满或光口接收链路失锁会触发整包边界优雅停流并保留诊断，支持单发、单收和全双工独立配置。

FPGA 内部数字回环在 TX 插值之前取样，在 RX 抽取之后的入口注入，因此能逐样点精确比较。数字回环 FIFO 满时会暂停该检查路径，不能用其结果证明不可暂停的真实 ADC 连续采样性能。

| 时钟域 | 配置频率 | 主要功能 |
| --- | --- | --- |
| Ethernet | 312.5 MHz，周期 3.200 ns | 40G MAC、控制、协议头和流控 |
| DDR UI | 约 300 MHz，由 MIG 生成 | DDR4 突发读写与自检 |
| DAC AXIS | 62.5 MHz | 每拍 8 个复数样点，基础 500 MS/s |
| ADC AXIS | 62.5 MHz | 每拍 8 个复数样点，基础 500 MS/s |
| PS AXI | 约 100 MHz | 初始化握手与通用邮箱 |

ADC 和 DAC 分别由 RFDC 的 `clk_adc1` 和 `clk_dac2` 输出 78.125 MHz，再由独立混合模式时钟管理器（MMCM）生成 62.5 MHz。板载 200 MHz PL 参考钟不再送入 ADC MMCM。两套数据时钟仍按独立时钟域处理，SYSREF 分别同步。

多位配置和状态通过 XPM 整组握手传递，数据通过异步 FIFO 传递。停流先禁止新 DDR 事务，再等待已接受的读写完成。诊断保持到下一次明确清零或启动。宽 MAC 模式和采样率只能在停流后修改。

RFDC 固定为 ADC/DAC 各 5 GS/s、10 倍抽取/插值、C2C 复数模式及 Fine NCO。活动通道为 Tile 3，对应 DAC6/7 和 ADC6/7。PL 依次提供 500、250、125、62.5 MS/s，62.5 MS/s 是额外的整数档。15 tap 半带系数为 `[-3,0,25,0,-112,0,602,1024,602,0,-112,0,25,0,-3]/2048`，定点输出保留高 14 位。当前仅验证了 02 号板的指定单音和接线，未扫描频率响应。

锁定的 RFDC 配置中，细混频数控振荡器（NCO）的初始频率为 1.5 GHz。处理器初始化时将 Tile 3 的 ADC 和 DAC 有效数字块 0 分别设为 0 MHz、0°，再读回检查。频率绝对误差须小于 10⁻⁶ MHz，且相位偏置须为零，否则初始化失败。运行时仍可通过邮箱调整 NCO 和数字步进衰减器（DSA）。

阶段 A 经过原 64 位 UDP 栈，阶段 B 的宽 MAC 模式在 256 位 Ethernet 帧接口处直接封装、解析 UDP 9102，控制和 ARP 继续走原栈。宽接收通路分级计算 UDP 校验和，最后一拍后等待 6 个 Ethernet 周期再发布整帧，期间由 MAC 帧 FIFO 缓冲后续输入。宽发送通路在接收报文元数据后，用额外两拍计算 IPv4 校验和，再发送报文头。UDP 端点先寄存首拍，再检查协议头，避免 RAM 输出经过协议比较后直接控制同一 RAM 的读取。流入口进一步寄存协议头，再做 64 位序号与补零判断，使 MAC 存储器读路径和序号算术分处不同周期。

独立组件在 3.103 ns 时钟约束下布局布线，接收组件得到 WNS +0.341 ns、WHS +0.043 ns，见 [接收组件报告](reports/mac_rx_timing_routed.rpt)。发送组件得到 WNS +0.506 ns、WHS +0.069 ns，见 [发送组件报告](reports/mac_tx_timing_routed.rpt)。这些结果的范围仅限相应组件。当前宽模式沿用 500 MS/s RFDC 配置，625～1000 MS/s 需要按正式方案先取得实板 DDR4 与主机持续带宽，再冻结相应 RFDC 配置并单独构建，当前未承诺这些速率。

### DDR4 控制器效率和共享总线带宽

[环形缓冲测试](sim/tb_stream_axi_ring.sv)使用两种存储器模型。原模型允许 AXI 读、写数据通道同拍传输，稳态效率为读写成交拍数之和除以两倍稳态周期数。93.898% 表示控制器流水线效率，不能直接换算为 DDR4 持续带宽。

共享模型按 32 位 DDR4-2400 的理论上限 76.8 Gb/s 计算。每个 300 MHz 用户时钟周期最多读或写一个 256 位数据字，方向切换留 4 拍，每 2,340 拍中保留 105 拍刷新。计入起播、排空和测试末尾等待，72,582 拍内读写各 32,640 拍，转向 985 次，刷新占 3,255 拍。总线利用率为 89.940%，读写合计 69.074 Gb/s。每个 TX 样点写入、读出各一次，因此对应的有效样点流量为 34.537 Gb/s。RX 使用片上缓存，不占用 DDR4。

| 复数采样率 | 5.0 GS/s 射频时钟分频 | sc16 样点流量 | DDR4 读写合计需求 | 模型带宽减去需求 |
| --- | --- | --- | --- | --- |
| 500 MS/s | ÷10 | 16 Gb/s | 32 Gb/s | 37.074 Gb/s |
| 625 MS/s | ÷8 | 20 Gb/s | 40 Gb/s | 29.074 Gb/s |
| 1,000 MS/s | ÷5 | 32 Gb/s | 64 Gb/s | 5.074 Gb/s |

625 和 1,000 MS/s 是整数分频候选档，需单独配置射频转换器和接口时钟并重新构建。表中裕量只适用于上述转向、刷新和突发传输假设。实板带宽及主机持续吞吐见本文开头的实测记录。

## 网络协议

默认 FPGA 地址为 `192.168.42.2`，MAC 为 `02-47-41-00-00-02`。静态对端绑定默认关闭。控制和 ARP 使用动态缓存。宽模式从合法 HELLO 学习会话对端的 IP/MAC，STOP 或重新启动会清除会话。宽模式要求无 IPv4 选项、无分片，验证 IPv4 校验和及非零 UDP 校验和，合法的 IPv4 零 UDP 校验和可接受。MTU 应设置为 9000。

UDP 9102 使用小端字段。仅支持 `stream_id=0` 和 `sc16`，数据包样点数为 8～2040 且必须为 8 的整数倍。默认每包 2040 个复数样点，每个样点按有符号 16 位 I、16 位 Q 排列，低两位应为零。

| 数据头字节偏移 | 长度 | 字段 |
| --- | --- | --- |
| 0 | 2 | `magic=0x4753` |
| 2 | 1 | `version=1` |
| 3 | 1 | 类型，TX=1、RX=2、CREDIT_STAT=3、HELLO=4、STOP=5 |
| 4 | 2 | `stream_id` |
| 6 | 2 | `nsamples` |
| 8 | 8 | `pkt_seq` |
| 16 | 8 | `sample_seq` |
| 24 | 8 | `format_status`，低 8 位为 1，第 8～10 位为 U/O/S |

数据头为 32 B，HELLO/STOP 只有数据头。CREDIT_STAT 为独立的 48 B 结构，偏移 6 的保留字为零，偏移 8、16、24 分别为已消费样点数、可用 DDR 字节数、DDR 已用字节数，偏移 32、36、40、44 分别为 32 位 U/O/S 计数和快照序号。U 表示 TX 欠载事件，O 表示 RX 整包溢出，S 表示缺包或迟到/乱序错误。流控按主机已发送量减去硬件实际消费量估计在途数据，包含跨域 FIFO 中的数据，不只依据延迟到达的 DDR 水位。

CREDIT_STAT 的时间节拍和已接收 TX 包数节拍可以分别配置，任一到期即触发。DDR 水位进入或离开低水位、高水位区域，以及 U/O/S 计数变化，也会触发状态包。默认时间间隔为 625,000 个 Ethernet 周期、包数间隔为 64 包，低水位 32 MiB、高水位 128 MiB。时间节拍或包数节拍写 0 可单独关闭，水位阈值写 0 关闭对应比较。下游暂停接收时保持当前报文不变，期间的新触发合并为下一份状态快照。

在 `stream_control.py configure` 中，`--watermark` 设置起播水位，`--target-buffer-bytes` 用于核对主机的 `stream_bench --buffer-bytes`，两端的目标缓冲大小需手动填为同一值。目标缓冲按每包 8,160 B 的整数包计，必须能达到起播水位。客户端自动选择不超过 625,000 拍的信用间隔，使一个间隔内消耗的字节量不超过两项水位较小值的四分之一。手动指定 `--credit-cycles` 时执行同样检查。例如 500 MS/s、64 KiB 起播、128 KiB 目标缓冲时，间隔最多 2,560 拍（8.192 μs）。这个上限没有计入电脑调度和往返延迟。

`u47_open` 沿用原接口并使用窄模式默认值。`u47_open_paced`、Python 的 `Stream(wide=..., tx_gbps=...)` 和 `stream_bench --wide --tx-gbps` 按主机所选模式限速，须与板端配置一致。省略速率时窄模式上限为 18.5 Gb/s，宽模式默认 24 Gb/s，可指定至 40 Gb/s，宽模式设 0 时只依据信用发送。限速按无 VLAN 的以太网线速估算，每个 8,192 B UDP 负载计 8,258 B。窄模式最多积累 4 个满长帧的额度，宽模式最多 64 KiB。压测参数 `--rate` 单独控制应用生成样点的速率。

缺包默认补零以保持时间轴，迟到包丢弃，按配置也可遇缺包停流。对样点长度、keep/last 不合法的包会停流。256 位宽模式先保存并验证完整 Ethernet 帧，阶段 A 的流入口发现负载错误前可能已写入部分数据，因此停流后应清零再重启，不支持整包 DDR 回滚。

UDP 9100 沿用 24 B 控制头，格式为 `<HBBIIHHII>`，依次为 magic `0xA7E1`、版本 1、读写操作码、请求序号、字节地址、字数、flags、保留状态、保留字。读操作码为 1，写为 2。响应采用原操作码按位或 `0x80`。[控制客户端](host/python/stream_control.py) 的 `status` 用操作码 3 读取 INFO 的第 4 个字，`0xD4B32026` 对应 v1，`0xD4B42026` 对应 v2，其他值标为 unknown。

## 寄存器

地址按字节计数。除停止请求外，配置修改要求流式通路停止。错误访问返回 AXI SLVERR，客户端将其作为失败报告。

| 地址 | 访问 | 含义 |
| --- | --- | --- |
| `0x00` | R | 标识 `0x47535431` |
| `0x04` | R | ABI `0x00010000` |
| `0x08` | R | bit0 PS 就绪、bit1 通路忙、bit2 DDR 校准、bit3 停流告警 |
| `0x0c` | RW | bit0 启动、bit1 数字回环、bit2 遇缺包停流、bit3 清零脉冲、bit4 禁用 TX（单收）、bit5 禁用 RX（单发） |
| `0x10` | RW | 0/1/2/3 对应 500/250/125/62.5 MS/s |
| `0x14` | RW | TX 起播字节水位，32 B 对齐，默认 64 MiB |
| `0x18` | RW | 静态对端绑定开关，默认 0 |
| `0x1c` | RW | 静态对端 IPv4 |
| `0x20/0x24` | RW | 静态对端 MAC 低 32 位/高 16 位 |
| `0x28` | RW | 0 为阶段 A，1 为 256 位宽 MAC 通路 |
| `0x2c` | RW | CREDIT_STAT 时间间隔，Ethernet 周期数，默认 625,000，0 关闭 |
| `0x30/34/38/3c` | R | U/O/S 和 DDR AXI 错误数 |
| `0x40/44` | R | DDR 已用/可用字节数 |
| `0x48/4c` | R | 实际消费样点低/高 32 位，先读低位冻结完整值 |
| `0x50` | R | ADC I/Q 配对队列溢出错误数 |
| `0x54` | RW | CREDIT_STAT 的 TX 包数间隔，默认 64，0 关闭 |
| `0x58/5c` | RW | CREDIT_STAT 低/高水位字节数，默认 32/128 MiB，0 关闭对应阈值 |
| `0x60` | R | 宽接收分类、UDP 端点与流入口的协议格式错误累计计数 |
| `0x64` | R | MAC 接收帧缓冲溢出计数 |
| `0x70/74` | RW | PL–PS 通用邮箱参数（支持 RFDC NCO 频率/相位复位及 UART1 DSA 衰减设置） |
| `0x78` | RW | 邮箱命令，序号在高 16 位 |
| `0x7c` | R | 邮箱完成序号、错误码、存活/忙状态 |
| `0x80/84` | R | 邮箱返回值 |
| `0x90` | RW | DDR 自检，bit0 运行请求，bits2:1 为单写1/单读2/同时读写3，写 bit3 清零，读 bit3 为忙 |
| `0xa0～0xcc` | R | 先读 `0xa0` 冻结 384 位自检计数，按下文顺序读出 |

自检计数依次为 written64、read64、cycles64、window_written64、window_read64、compare_errors32、axi_errors32。窗口为 300,000,000 个 DDR UI 周期，不能未经校准就当作精确一秒。单读要求先完成一整圈写入。同读写模式避免覆盖尚未读完的地址。停止请求会等已接受事务结束，随后才把 MIG 交回流式通路。

## 本机离线复现

以下命令在工程根目录执行。测试模拟器只绑定 `127.0.0.1`。

```powershell
.\scripts\build_host.ps1
.\build\host\test_native.exe
py -3.12 -X utf8 -m unittest discover -s host\tests -p 'test_*.py' -v
py -3.12 -X utf8 scripts\run_host_tests.py --long
python scripts\run_rtl_tests.py
py -3.12 -X utf8 host\python\stream_control.py --dry-run configure --rate 125 --digital-loopback
```

MATLAB 接口单次写一包再读取的测试需启动一包起播水位的模拟器，两个终端依次执行下面的命令。它只验证 DLL 绑定和数据搬运。

```powershell
py -3.12 -X utf8 host\python\protocol_simulator.py --port 19104 --watermark 8160 --seconds 180
& 'D:\Program Files\MATLAB\R2023b\bin\matlab.exe' -batch "addpath('host/tests');test_matlab"
```

Python NumPy 数组为 DLL 内存的视图，只能在 `tx_block` 或 `rx_block` 的 `with` 块内使用。要保留数据须在块内复制。MATLAB 的 `loadlibrary` 包装会复制样点。每个会话只允许一个应用发送线程和一个应用接收线程，关闭前结束调用和租借。`custom_alloc/custom_free` 成对提供，默认 64 B 对齐分配，不依赖 CUDA。电脑端二进制使用 Windows x64，复制时一并携带 `build/host/libwinpthread-1.dll`。Python 包装需要 NumPy，MATLAB 包装需要可用的 `loadlibrary` C 编译器。

Vivado 和 Vitis 构建入口如下。长构建限制为两个任务并将相关后台进程设为 BelowNormal，IP 生成和复用缓存保存在 `build/`，一次性临时文件放系统 TEMP。

```powershell
$env:PROCESSOR_ARCHITECTURE='AMD64'
& 'D:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat' -mode batch -source scripts\create_system.tcl
py -3.12 -X utf8 scripts\stage_network.py
py -3.12 -X utf8 scripts\generate_stream_top.py
& 'D:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat' -mode batch -source scripts\build_stream.tcl
.\scripts\build_firmware.ps1 -Xsa build\system\rf_usrp_stream_v1.xsa
py -3.12 -X utf8 scripts\baseline_manifest.py verify
py -3.12 -X utf8 scripts\package_release.py
```

MIG 初次建立使用 [IP 配置脚本](scripts/configure_ip.tcl)。现有项目的 IP 缓存可直接复用。仅需恢复已完成路由设计的签核和位流/XSA 导出时，可为 `build_stream.tcl` 增加 `-tclargs export-only`，不用重跑综合及布局布线。`package_release.py` 检查整机签核、最终 XSA/ELF 配对、XSA 内嵌位流与独立位流一致性后生成发布清单。

本次构建前已将工程目录内原有的 ELF、配对记录、符号表和大小记录备份到 [firmware](build/archive_v1_signed/firmware/)。这份 ELF 与 v1 发布包内的 ELF 哈希不同，二者各自符合配对记录。恢复 v1 时以原发布包为准。

完整构建首次启动时将原位流、XSA 和两个设计检查点保存到 `build/archive_v1_signed/`，将报告和签核指标保存到 `reports/archive_v1_signed/`。之后每次构建在打开工程前移除旧的 `reports/system/metrics.txt`。v2 默认发布到 `01_board_release/v3_1_stream`，`--dest` 可指定其他空目录。发布脚本拒绝写入已签核的 `v3_0_stream` 及其子目录，也拒绝把旧位流重新作为 v2 发布。

## v2 整机签核与限制

`stream_top` 在 `xczu47dr-fsve1156-2-i` 上同时实现阶段 A 和 256 位宽 MAC 通路。[签核范围](reports/system/metrics.txt)为 `FULL_STAGE_A_AND_WIDE_SYSTEM`，`PASS=1`。[路由报告](reports/system/route_status.rpt)显示，139,570 个可布线网络全部完成布线，路由错误为 0。首次布线即满足时序要求，未启用布线后物理优化。

[布线后时序报告](reports/system/timing_routed.rpt)给出的全设计最差建立时间裕量（WNS）、保持时间裕量（WHS）和脉宽裕量（WPWS）分别为 +0.009、+0.011 和 +0.039 ns。三类检查的违例端点均为 0。[总线偏斜检查](reports/system/bus_skew.rpt)共报告 28 条路径，最小裕量为 +2.453 ns。下表列出主要时钟域内的裕量。全设计最小脉宽裕量出现在 DDR4 的 `pll_clk[0]` 和 `pll_clk[1]`。

| 时钟域 | 频率（MHz） | WNS（ns） | WHS（ns） | WPWS（ns） |
| --- | ---: | ---: | ---: | ---: |
| 以太网发送 `txoutclk_out[0]` | 312.500 | +0.009 | +0.011 | +0.600 |
| 以太网接收 `rxoutclk_out[0]` | 312.500 | +0.237 | +0.011 | +0.448 |
| DDR4 用户接口 `mmcm_clkout0` | 300.120 | +0.069 | +0.011 | +0.089 |
| ADC `clk_out1_system_clk_wiz_adc_0` | 62.500 | +9.104 | +0.012 | +7.350 |
| DAC `clk_out1_system_clk_wiz_0_0` | 62.500 | +6.896 | +0.013 | +7.360 |
| PS 控制 `clk_pl_0` | 100.000 | +3.300 | +0.012 | +3.000 |
| 光口管理 `clk_out1_demo_management_clock` | 100.000 | +8.414 | +0.041 | +3.200 |
| `pl_clk` | 200.000 | +4.270 | +0.055 | +2.225 |

[布线后资源报告](reports/system/utilization_routed.rpt)列出 66,077 个 LUT（15.54%）、66,148 个寄存器（7.78%）、144.5 块 BRAM（13.38%）、44 块 URAM（55.00%）和 3 个 DSP（0.07%）。

- [约束覆盖检查](reports/system/timing_checks_routed.rpt)中，无时钟端点和内部未约束端点均为 0。`pl_sysref_p` 未设置输入延迟，`c0_ddr4_reset_n` 和两个 LED 未设置输出延迟。发送域建立时间仅余 9 ps，以上结果只适用于本次器件、约束和布线。
- [设计规则检查](reports/system/drc_routed.rpt)无错误，保留 3 条 PDCN-1569 和 1 条 RTSTAT-10 警告。[方法学报告](reports/system/methodology_routed.rpt)保留 1 条 TIMING-54 严重警告。光口管理时钟与 `pl_clk`、收发时钟之间的时钟组约束可能影响作用域外的路径。
- [原始 CDC 明细](reports/system/cdc_routed_raw.rpt)中 8 条 CDC-11 和 1 条 CDC-13 的源、目的引脚与 v1 逐一相同。[签核脚本](scripts/signoff.tcl)仅沿用这 9 条 AMD RFDC IP 豁免，[豁免后](reports/system/cdc_routed.rpt)严重告警为 0，仍有普通警告。[v1](reports/archive_v1_signed/waivers.rpt) 和 [v2](reports/system/waivers.rpt) 两份豁免报告的 CDC-11 行均显示总数 7、已豁免 8、剩余 −1，与原始明细不符。上述统计按豁免前后的逐条记录核对，未增加 CDC 或设计规则豁免。

[Vitis 构建日志](build/firmware/bsp/vitis.log)显示平台构建成功。[固件配对记录](build/firmware/artifacts.txt)中的 XSA 和 ELF 哈希与交付文件一致。[ELF 各段大小](build/firmware/size.txt)为 text 288,944 B、data 9,164 B、bss 95,024 B。[编译日志](build/firmware/compile.log)无错误，保留 `main.c` 中 3 条有符号与无符号整数比较警告。

## v1 整机签核与限制

签核对象为同时包含阶段 A 和 256 位宽 MAC 通路的 `stream_top`，器件为 `xczu47dr-fsve1156-2-i`。全部 139,456 个可布线网络均已完成路由，路由错误为零，见 [路由报告](reports/archive_v1_signed/route_status.rpt)。

| 指标 | 布局布线后结果 | 证据 |
| --- | --- | --- |
| 最差建立时间裕量 WNS | +0.004 ns | [完整时序报告](reports/archive_v1_signed/timing_routed.rpt) |
| 最差保持时间裕量 WHS | +0.010 ns | 同上 |
| 最差脉宽裕量 WPWS | +0.039 ns | 同上 |
| DRC Error | 0 | [设计规则检查](reports/archive_v1_signed/drc_routed.rpt) |
| Critical CDC | 原始 9 处，精确豁免后 0 处 | [原始报告](reports/archive_v1_signed/cdc_routed_raw.rpt)、[豁免后报告](reports/archive_v1_signed/cdc_routed.rpt)、[豁免清单](reports/archive_v1_signed/waivers.rpt) |
| 无时钟端点 / 内部未约束端点 | 0 / 0 | [约束覆盖检查](reports/archive_v1_signed/timing_checks_routed.rpt) |
| 总线偏斜最小裕量 | +2.550 ns，26 条路径 | [总线偏斜报告](reports/archive_v1_signed/bus_skew.rpt) |
| LUT / 寄存器 | 49,024（11.53%）/ 52,236（6.14%） | [资源报告](reports/archive_v1_signed/utilization_routed.rpt) |
| BRAM / URAM / DSP | 163.5（15.14%）/ 44（55.00%）/ 525（12.29%） | 同上 |

签核有以下边界，后续实板验证时需一并核对。

- WNS 仅 +0.004 ns，时序余量很小。该结果只对应当前器件、速率等级、IP 配置、约束与已路由设计，修改后须重新构建。
- 9 处 CDC 豁免由本工程设置。已检查 RFDC 生成源码，其中 8 处 CDC-11 对应各 Tile 独立的 fabric clock-valid `xpm_cdc_single`，另 1 处 CDC-13 对应初始化期间的 MTS FIFO 使能。豁免按精确源、目的引脚绑定，未降低严重等级，依据见 [签核脚本](scripts/signoff.tcl)。这是本工程审查判断，不能理解为原始 CDC 报告没有 Critical 项，也不是厂商对本工程的认证。
- [方法学报告](reports/archive_v1_signed/methodology_routed.rpt) 保留 TIMING-6、TIMING-7 和 TIMING-54 三条 Critical Warning。前两项涉及 `RFADC1_CLK` 与 `clk_pl_0` 之间没有共同主时钟或节点，后一项涉及 MAC 厂商 IP 的作用域时钟约束。尚未用实板验证这些告警所涉及的初始化、时钟和控制路径。
- DRC 保留 26 条 DCIRST-1 Warning，提示 DDR 的 DCI I/O 未使用 DCIRESET，另有 DSP 流水线等 Warning，均未隐藏。DCI 功能及 DDR 校准需上板确认。
- SYSREF 输入 `pl_sysref_p`、DDR reset 输出及两个 LED 没有常规 I/O delay，详细端点保留在约束覆盖报告。内部端点全部受约束，不代表这些外部端口已取得板级时序验收。

Vitis 2025.2 已从最终路由 XSA 重新生成 BSP 并编译 `rf_usrp_stream_init.elf`。固件大小为 text 287,120 B、data 9,164 B、bss 95,008 B，原源码编译 Warning 保留在日志中。XSA/ELF 哈希见 [构建配对记录](../../01_board_release/v3_0_stream/reports/artifacts.txt)。

## DDR 独立组件证据

[组件报告](reports/ddr_component/) 对应 `ddr_bandwidth_top`，WNS 为 0.117 ns、WHS 为 0.017 ns、WPWS 为 0.039 ns，DRC Error 为 0，Critical CDC 为 0，LUT 为 11,488，寄存器为 14,087。4 个 CDC Warning 来自调试集线器，未修改严重级别。该组件位流与 XSA 只作为离线构建证据保存在 `build/ddr_component/`，不充当完整流式系统发布包。

DDR 几何配置采用 `MT40A512M16HA-083E` 的 8 Gbit x16 结构，两颗并联 32 位，共 2 GiB。板上实拍丝印 D9TBK 对应的完整订货号本轮未独立核实。MIG 采用 DDR4-2400、833 ps，IP 枚举输入周期为 4998 ps，与名义板载 200 MHz 的 5000 ps 相差约 400 ppm。该组件未单独上板。两板校准和带宽数据来自完整流式系统，未使用外部仪表测量参考钟。

## 现场复现

再次上板须取得当次授权、确认共板服务空闲，并核对两板 USB 位置、芯片 DNA、光口和待恢复固件。PC1 的两个 JTAG 序列号同为 `15051A`，不能只按序列号选择。重复测试时仅保持目标板的 JTAG 接口可见，核对 DNA 后使用 `v3_3_stream` 的 `program_stream.tcl`。在 `finally` 中重新启用被隔离的接口。确认目标光口和路由、初始化完成、控制字为零、自检空闲及 DDR 校准正常，再开始测试。流式固件使用 UDP 9100 控制、9102 收发。

DDR 自检使用控制脚本的 `bist clear` 清零。单写时用 `bist write` 写满至少一圈，停止后再用 `bist read` 检查单读。双工用 `bist duplex`，等待写、读累计字节数均超过 2 GiB，跨多个窗口计算带宽，核对比较错误和 AXI 错误。各次以 `bist off` 结束，确认忙位清除后再切换模式。

以下示例用于 PC1 测试目录，在 02 号板已加载流式固件、目标地址仅经对应网口可达时执行。数字回环启动前先清零并配置，程序退出时停流，确认控制字为零。

```powershell
$python = 'G:\pkg_analysis_env\Scripts\python.exe'
$ctrl = @('host\python\stream_control.py', '--peer', '192.168.42.2')
& $python @ctrl configure --rate 125 --wide --digital-loopback
if ($LASTEXITCODE) { throw 'configure failed' }
try {
    & $python @ctrl start
    if ($LASTEXITCODE) { throw 'start failed' }
    .\build\host\stream_bench.exe --ip 192.168.42.2 --mode counter --wide --rate 125000000 --seconds 60.2 --continuous --tx-cpu 5 --rx-cpu 7
    if ($LASTEXITCODE) { throw 'benchmark failed' }
} finally {
    & $python @ctrl stop
    & $python @ctrl stop
    & $python @ctrl read 0x0c
    & $python @ctrl status
}
```

`--continuous` 从第一块接收数据开始计时，单发从板端首次报告已消费样点开始计时。测量窗口结束时继续供数并截取统计，随后关闭会话，不要求排空缓冲。默认有限模式会等待排空，适合本机模拟器。单向测试要在配置和压测两处同时加 `--tx-only` 或 `--rx-only`，去掉数字回环标志。单收只检查传输完整性。

模拟电回环去掉 `--digital-loopback`，压测使用 `--mode tone --tone 0.375 --amplitude 2048`。幅度参数为 14 位峰值码，左移两位写入 sc16。邮箱目标 0 和 2 分别为 DAC 和 ADC，频率单位为 kHz。每次改频后确认两端读数，先进行 1.05 秒峰值检查，再运行长测。结束后停流，将 NCO 归零，复核两路输出电流并再次停流。按现役恢复步骤逐板验证，原始记录中附有各次参数和状态。
