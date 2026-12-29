# 1.1.53 — a139 真相：转码 HLS 中转

Jason 两张 a139 诊断截图把真相拍出来了：移动云盘直链返回的不是文件字节、也不是防盗链错误页，而是**转码 HLS 主播放列表**——响应体 `#EXTM3U #EXT-X-VERSION:4`，带独立音频 rendition（`EXT-X-MEDIA:TYPE=AUDIO,URI="stream/0/audio.m3u8?..."`）和 1080p variant（`EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1920x1080`），主机 `*.mcloud.139.com`，状态 200、类型 text/plain。1.1.51 的非媒体识别把这份播放列表当错误页拒了，所以 a139 一直「视频连接超时」。

## 修复：中转完整支持 HLS

- **识别**：小体积 text/mpegurl 回答整包读入检查，`#EXTM3U` 开头一律判媒体；探针（Range bytes=0-0）拿到播放列表直接判通过，不再换策略重试、不再报非媒体。普通错误页（text/plain 非播放列表）仍按 1.1.51 换策略重试、绝不透传。
- **重写**：播放列表里全部 URI 改写为中转子资源——variant、音频 rendition、segment、EXT-X-KEY、EXT-X-MAP 等 `URI="…"` 属性与裸 URI 行，相对地址按播放列表最终跳转地址解析，签名 query 原样保留；音视频 rendition 保留不丢。
- **子资源拉取**：variant/音频列表再次重写，分片/密钥/init 段流式中转并 honoured Range（含 139 式 200 部分内容规范化），请求带本会话已学到的成功策略请求头、跟随跳转、跨域丢弃 WebDAV 鉴权。
- **回答形态**：Range 请求拿到播放列表时回 200 全文 + `application/vnd.apple.mpegurl`；WebDAV 点播探针确认 HLS 后把中转地址改名为 `playlist.m3u8`，播放器走 HLS 管线（格式提示、去广告过滤）而不是按原文件扩展名猜。
- 其他网盘若返回 m3u8 同样受益；普通文件分段/单请求路径不变。

## 回归清单（逐项验证方式）

| 已修功能 | 验证方式 | 结果 |
|---|---|---|
| 采集播放 + 去广告回退 | 既有采集回退/过滤测试全量跑；本版未改采集与去广告代码（diff 审计），本地 m3u8 仍走既有 loopback 分流 | 见交付报告测试数 |
| WebDAV 各网盘中转（115/123/139/189/百度/夸克/UC） | `test/media_server_test.dart` 全量跑：鉴权跨域丢弃、Range 规范化、139 策略/错误页换策略、分段流式/续传，新增 139 HLS master 重写+variant/segment/key 拉取 mock | 真机各网盘可播待 Jason 实测 |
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

自动化全量测试与 analyze 见交付报告。无 Jason 移动云盘账号：a139 转码 HLS 能否开播、音画是否齐、拖动是否正常以打包真机实测为准，不宣称已修好。
