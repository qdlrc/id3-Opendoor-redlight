# ID.3 车机「开门亮灯」联动 —— 车门状态映射到 ID.Light 灯带

打开哪一侧的车门，车头那条 **ID.Light 灯光精灵** 就在对应那一侧亮红：

| 门的状态 | 灯带表现 | 内部代号 |
|---|---|---|
| 四门全关 | 熄灭（队列清空） | — |
| 左侧任一开（左前/左后） | **左段红** | `left` = purpose 60 |
| 右侧任一开（右前/右后） | **右段红** | `right` = purpose 62 |
| 左右都有开 | **中段红** | `mid` = purpose 64 |

响应约 1 秒。不改固件、不改配置、不装 App，**只读车门状态 + 只操作自己的那一条灯效队列项**。

在 VW ID.3（LG 出品 MIB3 车机，AGP + QNX 双系统，aarch64）上实车验证，重启后自动拉起。

## 已验证环境

| 项目 | 值 |
|---|---|
| 车型/主机 | 大众 ID.3，MIB3（AGP + QNX 双系统，aarch64） |
| 灯带 | ID.Light 灯光精灵，`playerServiceSw 8.9.1` |
| 门状态服务 | `vehicledynamics`，IPv6 `[fd53:7cb8:383:3::73]:49525` |
| 灯光服务 | SmartLight，`[fd53:7cb8:383:3::73]:49520`，灯效库 58 条 |
| 接入方式 | `ssh root@<车机IP>`（本车 22 端口，密钥免密） |
| 脚本 | 纯 `sh` + `curl`，车机上没有 jq，解析靠 `grep -o` / `sed` |

## 快速开始

```bash
git clone https://github.com/qdlrc/id3-Opendoor-redlight.git
cd id3-Opendoor-redlight

# 1) 把三个文件丢到车机同一目录
scp scripts/doorlight.sh scripts/doorlight-autostart-block.txt scripts/install.sh \
    root@10.173.189.1:/tmp/dli/

# 2) 安装（幂等：探活 → 部署 → 备份并追加自启段 → 立即拉起）
ssh root@10.173.189.1 'sh /tmp/dli/install.sh'

# 3) 体检（只读，随时可跑）
ssh root@10.173.189.1 'sh /tmp/dli/selftest.sh'

# 4) 去开一扇门，回来看反应
ssh root@10.173.189.1 'tail -f /data/smartlight-door/doorlight.log'
```

不用重启车机就能生效。**想验证重启后还在不在，重启一次再跑 `selftest.sh`，按第 6 节四项核对。**

## 三个必须记住的数字

| 数字 | 含义 | 违反的后果 |
|---|---|---|
| **1 秒** | 读门周期的上限 | 更快（0.5s / 0.25s）会让**中控屏和小仪表频闪** —— 本项目最大的坑 |
| **0** | 门状态不变时的请求数 | 静止时周期性重发，灯带和屏幕都会闪 |
| **先加后删** | 切换灯效时先 POST 新的再 DELETE 旧的 | 反过来会有一瞬间灯灭，看起来像闪 |

为什么 1 秒是硬上限：`vehicledynamics/doorsStatus` **不是给你专用的接口，它是整条车况数据的转发通道，两块屏的 HMI 也从这里取数**。以 4 次/秒去拉，等于把管子占满，HMI 取不到数就开始闪。实测 0.25s 必闪、0.5s 有复发风险、1.0s 跑满 900 秒仅 1 次瞬时失败。

## 原理

![运行时数据流](images/flow-data.png)

```
车门霍尔信号 → vehicledynamics :49525 (GET doorsStatus, 1 次/秒)
                     ↓
              doorlight.sh（单实例，/data，三态判定）
                     ↓  仅当状态变化时
              SmartLight :49520  POST / DELETE queuedpurposes
                     ↓
              ID.Light 灯带（60 左红 / 62 右红 / 64 中红）
```

三个关键认知：

1. **门状态从 `vehicledynamics` 拿，不是 `CarBody`。** 老资料里的 `CarBody :29715` 在这台车上已超时失效。
2. **点灯不是「设置属性」，而是往播放队列里塞一项。** `POST` 返回 201 并在 `Location` 头给出队列项地址，熄灭就是 `DELETE` 那个地址。项一旦入队就一直播，所以门开着不动时**完全不需要重发**——这就是「静止 0 请求」的来源。
3. **灯效服务只有一个播放器。** 左右同时亮两条灯效在 API 层不成立（后入队的会等待，不并存），所以双侧开门退让为中段红。

## API 速查

主机都是 IPv6，**curl 必须加 `-g`**，否则中括号被当通配符。

| 用途 | 请求 |
|---|---|
| 门状态 | `GET ...:49525/vehicledynamics/doorsStatus/` → `[{"name":"frontLeft","isOpen":false}, …]` |
| 服务状态 | `GET ...:49520/smartlight/` → `smartlightState:"ready"`、`brightness`、`skinId` |
| 灯效清单 | `GET .../smartlight/purposes/?$limit=25&$offset=N`（N=0/25/50，共 58 条 3 页） |
| 入队点亮 | `POST .../smartlight/queuedpurposes/` body `{"name":"62","purpose":"/smartlight/purposes/<uuid>"}` → 201 + `Location` |
| 撤销熄灭 | `DELETE .../smartlight/queuedpurposes/<id>` → 200 |
| 查队列 | `GET .../smartlight/queuedpurposes/`，空为 `{"data":[],"status":"ok"}` |

本方案用的三条灯效（`lgw` 组，固件不同 UUID 可能变，按编号重查）：

```
60 左段红 → b71063bf-ca21-5481-a41a-a7f02c175adb
62 右段红 → def37efe-ef9a-5bf8-a54c-a2ccdb043e0b
64 中段红 → dc8c29b9-6536-54e0-93ad-fdfe888da798
```

两个必踩的坑：`purpose` **必须是相对 URI**（写完整 URL 返回 400）；URL 里的 `$limit` 要转义或加单引号。

完整接口说明见 [`reference/api-reference.md`](reference/api-reference.md)，实测日志见 [`reference/doorlight.log.sample`](reference/doorlight.log.sample)。

## 脚本

```sh
# 正式运行（常驻）
setsid sh /data/smartlight-door/doorlight.sh live 0 >/dev/null 2>&1 &

# 跑 60 秒自测，结束后自动清队列
sh /data/smartlight-door/doorlight.sh live 60

# 模拟门状态（不碰真车）：文件里写 "L" / "R" / "L R" / 空
sh /data/smartlight-door/doorlight.sh sim 30
```

`scripts/` 里五个文件：

| 文件 | 用途 |
|---|---|
| `doorlight.sh` | 联动本体（v4.0，200 行 sh，md5 `b0e382c4…`） |
| `doorlight-autostart-block.txt` | 要追加到 `autostart.sh` 的自启段 |
| `install.sh` | 一键安装，幂等：探活 → 部署 → 备份并追加 → 拉起 → 自查 |
| `uninstall.sh` | 一键卸载，三步顺序固定：停进程 → 按标记摘自启段 → 删目录 |
| `selftest.sh` | 一键体检，**只读**：服务、灯效库、队列残留、文件完整性、实例唯一性、日志、真实 CPU |

脚本自带单实例锁（`/tmp/doorlight.lock`，用 `kill -0` + `/proc/<pid>/cmdline` 双重校验，避免 pid 复用误杀），退出时 `trap` 会删掉自己创建的队列项，所以 Ctrl-C 或 `kill` 之后灯一定灭。

## 开机自启

![开机自启链路](images/flow-boot.png)

```
开机 → /data/lge/wlan/hook.sh（SSH 钩子，同步执行）
        → /lge/app_rw/ssh/smartlight-agl/autostart.sh
            → 末尾 # >>> doorlight >>> 段（后台子 shell）
                → 等 /data 挂载 → 等 15 秒 → setsid 拉起 → 退出后 30 秒重拉
```

**挂载点是 `autostart.sh`，不是 `hook.sh`。** `hook.sh` 第 183 行**同步**调用 `autostart.sh`，也就是说不返回 SSH 就起不来；往它里面加东西等于拿自己的 SSH 通道做赌注。改挂 `autostart.sh` 后，即使这段写坏，最多影响灯效联动，SSH 一定还在。

自启段的每一处设计都有原因：

| 设计 | 为什么 |
|---|---|
| 整段包在 `( … ) &` 里 | 立即返回（实测 4ms），不阻塞 SSH 钩子 |
| `while [ ! -x … ]; sleep 5`（最多 24 次） | 开机时 `/data` 可能还没挂好，脚本还不可执行 |
| 再 `sleep 15` | 给 SmartLight 服务留启动时间，太早拉起会 POST 失败 |
| `setsid` | 脱离会话，SSH 断开或钩子退出都不影响它 |
| `while …; sleep 30` 守护 | 异常退出 30 秒内自动重拉，不用重启车机 |
| `# >>> / # <<<` 标记 | 卸载时用 sed 精确删整段，不留半截语法错误 |

`/data`（`/dev/sda20`）和 `/lge/app_rw`（`/dev/sda48`）都是持久 ext4；根分区只读，`/tmp` 是 tmpfs 重启即清。所以脚本放 `/data`，锁文件放 `/tmp`。

## 重启后的四项核对

```sh
ssh root@10.173.189.1 '
md5sum /lge/app_rw/ssh/smartlight-agl/autostart.sh     # ① 含自启段后的 md5
md5sum /data/smartlight-door/doorlight.sh              # ② 期望 b0e382c47cfe5ffd89c0592c9d74ac0d
head -3 /data/smartlight-door/doorlight.log            # ③ 有开机后的新 start v4.0
cat /tmp/doorlight.lock; ps -o pid,etime,args -p "$(cat /tmp/doorlight.lock)"   # ④ 单实例
'
```

参考值（本车验收时）：开机 22 秒后出现 `start v4.0 pid=7612`，`autostart.sh` md5 `af93a799de4db74cf9133f60522b0f9b`，锁文件与 pid 一致，实例数 1。你的 `autostart.sh` md5 会因追加内容而异，**只要自启段在、`sh -n` 通过就行**——`selftest.sh` 会一起检查。

## 调参

只有一个参数需要小心：

| 想改 | 改哪里 | 注意 |
|---|---|---|
| 读门频率 | `doorlight.sh` 顶部 `DOOR_TICKS=8`（× `TICK=0.125` = 1 秒） | **别小于 8**，否则屏闪 |
| 换灯效（比如换颜色） | `P_LEFT` / `P_RIGHT` / `P_MID` 三个 UUID | 用 `purposes/` 清单按编号重查 |
| 响应更快 | 只能从「事件触发」上想办法，不能靠提高轮询频率 | 服务不支持推送（`?$subscribe` 返回 400） |
| 日志容量 | `>1048576` 轮转为 `doorlight.log.old` | 定时看 `.old` 就知道有没有异常 |

改完重启进程即可，不用重启车机：

```sh
kill "$(cat /tmp/doorlight.lock)"; sleep 1
setsid sh /data/smartlight-door/doorlight.sh live 0 >/dev/null 2>&1 &
```

## 故障排查

| 症状 | 原因 | 处置 |
|---|---|---|
| SSH 连接超时 | 车休眠/断电 | 上车通电，不是脚本问题 |
| 日志有 `POST … -> /queuedpurposes/xxx` 但灯不亮 | 服务成功、物理灯未响应 | 查电源状态/HMI 功能组；先手动点一次验证 |
| `POST` 返回 400 | `purpose` 写成了完整 URL | 改成相对 URI |
| 门开了但日志没有 `doors=[…]` | 读门没触发，或服务 `read error, hold` | 确认 `DOOR_TICKS` 不是 1 |
| 双侧开门只亮一侧 | 单播放器限制 | 设计如此，退让为中段红 |
| 中控屏 / 小仪表频闪 | 读门频率 >1 次/秒 | 把 `DOOR_TICKS` 改回 8 |
| 重启后灯效失效 | 自启段没生效 | 跑 `selftest.sh`，看上四项 |
| `ps | grep doorlight.sh` 数出两个进程 | grep 匹配到了执行命令的 shell 自身 | 用 `cat /tmp/doorlight.lock` 取 pid 再 `ps -p` |
| 日志「停在昨晚」 | 车机时钟走 UTC，比北京时间慢 8 小时 | 换算后再判断 |

### 三条危险操作黑名单

1. **不要在车机上跑 `grep -rla xxx /data /tmp /vw`** —— 极贵，SSH 一断它就成孤儿继续烧 CPU（本项目曾有两个分别烧了 23 分钟和 32 分钟，把开机负载顶到异常）。
2. **不要在远程命令行里 `ps -ef | grep doorlight.sh` 再 kill** —— 会匹配到正在执行你这条命令的 shell 自己，把自己杀掉，SSH 直接断。用锁文件取 pid，或 `ps -eo pid,args | awk '$3=="/data/smartlight-door/doorlight.sh"'`。
3. **不要 `DELETE /smartlight/queuedpurposes/`（不带 id）** —— 会清掉 CarPlay 导航等所有灯效。只删自己创建的那一条。

## 卸载 / 回滚

```sh
# 干净卸载（停进程 → 按标记摘自启段 → 删目录，顺序不能反）
ssh root@10.173.189.1 'sh /tmp/dli/uninstall.sh'

# 卸载但保留 /data/smartlight-door（只停 + 摘自启）
ssh root@10.173.189.1 'sh /tmp/dli/uninstall.sh keep'
```

第 2 步做完脚本会 `grep -c doorlight` 确认是 0，并 `sh -n` 校验语法；残留半截 `( … ) &` 会在下次开机报语法错误，别手改。

回滚到改动前：`cp -p /lge/app_rw/ssh/smartlight-agl/autostart.sh.bak-<时间戳> autostart.sh`，与备份时的 md5 核对（`install.sh` 会把改动前 md5 写进 `/data/smartlight-door/md5-before.txt`）。

## 边界与风险

- **左右灯效不能同时亮**（单播放器），双侧开门 = 中段红；**中段红只覆盖灯带中间一段**，不是整条变红。
- **只能轮询，不能订阅**（服务 `?$subscribe` 返回 400），所以响应下限是 1 秒。
- **判定口径是「门状态」，不是「人是否下车」**：开门就亮，哪怕只是拿个东西。
- **车机 loadavg 恒在 50+ 是数字失真**（实测 idle 73~77%，R 态 1~3 个），别据此判断卡顿。本方案实测 CPU 0.3%。
- **固件升级 / OTA 可能覆盖 `autostart.sh`**，届时自启段消失，重跑 `install.sh` 即可（幂等）。
- 修改车辆电子系统有风险，请自行评估；营运/租赁车辆先取得授权。

## 文件说明

```
id3-Opendoor-redlight/
├── README.md                            本文档
├── LICENSE                              MIT
├── .gitignore
├── docs/
│   └── 教程.md                          从零到开机的完整教程（16 节，含 ASCII 架构图）
├── images/
│   ├── flow-data.png                    运行时数据流图
│   └── flow-boot.png                    开机自启链路图
├── scripts/
│   ├── doorlight.sh                     联动本体（v4.0）
│   ├── doorlight-autostart-block.txt    自启段
│   ├── install.sh                       一键安装（幂等）
│   ├── uninstall.sh                     一键卸载 / 回滚
│   └── selftest.sh                      一键体检（只读）
├── reference/
│   ├── api-reference.md                 接口、UUID、限制速查
│   ├── deployed-md5.txt                 已验收的线上状态 + 备份清单 + 分区说明
│   └── doorlight.log.sample             实测日志样例（正常长什么样）
└── tools/
    └── make_diagrams.py                 重绘两张架构图（改配色/文字可复用）
```

同一个作者的其他车机改造（思路可对照）：

- [idlight-speed-warn](https://github.com/qdlrc/idlight-speed-warn) —— 读地图限速 + 仪表车速，超速点亮灯带橙色脉冲
- [idLight-Charging-Battery-Display](https://github.com/qdlrc/idLight-Charging-Battery-Display) —— 充电时灯带全程呼吸 + 上车 5 秒电量条
- [id-CarPlay-Speeding-Yellow](https://github.com/qdlrc/id-CarPlay-Speeding-Yellow) —— CarPlay 高德超速时点亮黄灯（截屏读图版）

**许可与免责：** MIT。仅供技术参考，作者不对任何直接或间接损失负责。
