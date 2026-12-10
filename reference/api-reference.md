# API 速查（实测）

主机均使用 IPv6 链路本地地址。curl 必须加 `-g`，否则中括号被当作通配符。

## 门状态

```
GET http://[fd53:7cb8:383:3::73]:49525/vehicledynamics/doorsStatus/
```

返回数组，字段 `name` + `isOpen`：

| name | 含义 |
|---|---|
| frontLeft | 左前门 |
| backLeft | 左后门 |
| frontRight | 右前门 |
| backRight | 右后门 |
| bonnet | 引擎盖 |
| trunkLid | 尾门 |

实测延迟 0.001~0.002 秒（HTTP 200）。

**警告：此接口是整条车况数据的转发通道，中控屏与小仪表也从此取数。轮询不要超过 1 次/秒。**

备用接口 `CarBody :29715` 在本车上已失效（超时），不要使用。

## 灯光精灵

基址 `http://[fd53:7cb8:383:3::73]:49520/smartlight/`

| 端点 | 用途 |
|---|---|
| `GET /smartlight/` | 服务状态：smartlightState=ready、brightness=60、skinId=0、playerServiceSw 8.9.1 |
| `GET /smartlight/purposes/?$limit=25&$offset=N` | 灯效清单，N=0/25/50，total=58，totalPages=3 |
| `GET /smartlight/queuedpurposes/` | 当前播放队列，空时为 `{"data":[],"status":"ok"}` |
| `POST /smartlight/queuedpurposes/` | 入队点亮 → 201 + `Location: /smartlight/queuedpurposes/<id>` |
| `DELETE /smartlight/queuedpurposes/<id>` | 撤销 → 200 |
| `GET /smartlight/players/` | 播放器列表，**只有一个 default** |
| `GET /smartlight/settinggroups/` | 13 个设置分组 |

### 入队体

```json
{"name":"62","purpose":"/smartlight/purposes/def37efe-ef9a-5bf8-a54c-a2ccdb043e0b"}
```

- `name` 可自定义（本方案用灯效编号 60/62/64 便于读日志）。
- `purpose` **必须是相对 URI**，写完整 URL 返回 400。

### 本方案用到的三条灯效（lgw 组）

| 编号 | 位置 | UUID |
|---|---|---|
| 60 | 左段红 | `b71063bf-ca21-5481-a41a-a7f02c175adb` |
| 62 | 右段红 | `def37efe-ef9a-5bf8-a54c-a2ccdb043e0b` |
| 64 | 中段红 | `dc8c29b9-6536-54e0-93ad-fdfe888da798` |

### 不支持的能力

- `?$subscribe` / 订阅推送 → 400，只能轮询。
- 同时播放两条灯效 → 单播放器，后入队者等待，不并存。
- 手动 trigger 的 `--hold` 上限 5 秒（队列方式不受此限）。

### 灯效分组（58 条）

sds 18、soc 13、lgw 6、default 5、dfb 3、hod 3、nav_turn 2、nav_lane 2、turtle 2、
prepare 1、standby 1、phone 1、pea 1
