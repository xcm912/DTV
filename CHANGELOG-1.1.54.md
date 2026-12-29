# 1.1.54 — a139 分片回答规范化 + 全链诊断

Jason 1.1.53 真机诊断截图：`状态200 主机hhhtkdhls.mcloud.139.com 直连上游 Content-Range无 长度595396 类型application/octet-stream 请求Range bytes=0- 139策略`，页面仍「视频连接超时」。播放器已经走完 master → variant → 分片，139 也把整段分片（约 595 KB）给了——卡住的是中转给播放器的回答形态。

## 根因

播放器请求分片用开放区间 `bytes=0-`，139 忽略 Range 回 200 整段、无 Content-Range。中转子资源路径此前把这种回答答成 **206，但既不带 Content-Range 也不带 Content-Length（chunked）**；有界窗口、139 式部分内容同样缺合成的 Content-Range。ExoPlayer/MPV/AVPlayer 对无范围说明的 206 会停滞或拒绝，于是数据明明到了却报超时。分片还被标成 octet-stream 且 URI 无扩展名时，播放器连类型都无从嗅探。去广告二次处理已核查：本地 loopback 播放列表只过滤、变体经代理、分片直达中转，带独立音频 rendition 时保留时间线不删段，不破坏这条链。

## 修复

- **分片回答全部规范化**（`media_server_proxy.dart` relayResource）：开放区间整段回 **200 + 准确 Content-Length**；有界窗口回 **206 + 合成 Content-Range + 准确长度**（上游忽略 Range 时中转切片）；139 式 200 部分内容、206 无 Content-Range 同样合成范围说明。普通文件单请求路径的 206 也补齐 Content-Range（总量未知时 `/*`）。
- **分片类型嗅探**：octet-stream 且无扩展名时看首字节——TS 同步字（每 188 字节 0x47）标 `video/mp2t`、fMP4 ftyp 标 mp4、ADTS 标 `audio/aac`、ID3 标 `audio/mpeg`，再把首块原样回放，不丢字节。
- **全链诊断**：失败页诊断行新增最近上游链，如 `链:列表200/4346→列表200/2195→分片200/595396(bytes=0-)`，下次截图一眼看出死在 master、variant、音频还是分片；只记种类/状态/长度/请求 Range，不记签名地址。
- 分片流加停滞超时，上游断流不再无限挂起等播放器超时。

## 回归清单（逐项验证方式）

| 已修功能 | 验证方式 | 结果 |
|---|---|---|
| 采集播放 + 去广告回退 | 既有采集回退/过滤测试全量跑；未改采集与去广告代码（diff 审计） | 见交付报告测试数 |
| WebDAV 各网盘中转（115/123/139/189/百度/夸克/UC） | `test/media_server_test.dart` 全量跑 + 新增 139 分片 200 octet-stream mock（开放区间 200/长度/TS 类型、有界窗口 206/Content-Range、全链诊断） | 真机各网盘可播待 Jason 实测 |
| 照片翻页 | 既有 `test/dav_photo_viewer_test.dart` 全量跑；未改照片代码 | — |
| 音频条 | 既有 `test/dav_audio_player_test.dart` 全量跑；未改音频代码 | — |
| 4K | 既有 `test/playback_tuning_test.dart` 全量跑；未改调优与分段参数 | 真机流畅度待实测 |
| 测速播放优先 | 代码审计：探针/测速规则未动 | — |
| TV 焦点 | 既有 tv_* 测试全量跑；未改焦点/遥控代码 | 真机遥控待实测 |
| Win 桌面不挡/托盘/源站行横滚 | 既有 `test/horizontal_mouse_scroll_test.dart`、`test/tray_icon_test.dart` 全量跑；未改 runner/托盘/横滚 | 真机桌面可点待实测 |
| 保亮引用计数 | 既有 `test/playback_wakelock_test.dart` 全量跑；未改保亮代码 | 真机息屏待实测 |

## 平台影响

共享播放路径：iOS/安卓手机平板/TV/Windows 的 WebDAV 点播一致生效；布局、遥控、Win 格局、音频条、采集路径不动。

## 验证边界

自动化全量测试与 analyze 见交付报告。无 Jason 移动云盘账号：a139 能否开播、音画是否齐、拖动是否正常以打包真机实测为准，不宣称已修好；若仍失败，失败页诊断行现带全链，截图即可定位死在哪一步。
