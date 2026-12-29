# 1.1.52 — 播放保亮引用计数 + 采集播放回退直连

Jason 两条真机反馈：iOS WebDAV mp4 播放时屏幕变暗直到息屏，并问其他端会不会也这样；随后采集播放又失败不能播。另强调修好的内容都要保住，不能修一个坏一个——本版附回归清单逐项核对。

## 息屏：根因与修复

全端核查结论：影视 / WebDAV / Emby / 直播共用同一播放器（EchoVideoPlayer），原保亮是「进页开、销毁关」的全局开关，没有引用计数。全局开关在各端分别是 iOS idle timer、安卓 `FLAG_KEEP_SCREEN_ON`、Windows `SetThreadExecutionState`，任一播放器暂停/销毁、media_kit Video 暂停、Chewie 全屏退出，都能把正在播的那个一起关掉——所以不止 iOS，安卓/TV/Win 同理，只是 iOS 先被实测到。iOS WebDAV mp4 走系统内核（自动模式）或 MPV 高兼容内核，两条路都受这个全局开关管。

修复：新增引用计数保亮租约（`lib/services/playback_wakelock.dart`），每个视频面只在实际播放（含缓冲）时持有，暂停/播完/出错/退出释放；最后一个租约释放才关全局开关。播放中位置更新会节流重申（10 秒一次），外部误关自愈；全屏退出、回前台时强制重申。Chewie 明确 `allowedScreenSleep: true` 不再碰开关；iOS FLV 直播改同租约并关掉 media_kit 自带开关。音频条不强制保亮，息屏可继续听（Jason 1.1.50 的音频条定位不变）。

## 采集播放：根因与修复

逐项排查 1.1.47–1.1.51 近期改动：WebDAV 中转分段/策略只作用于 WebDAV 中转 URL、音频归位只改 WebDAV 列表判定、类型判定不进采集路径、测速探针规则未动。真正的缺口在采集开播链本身：采集 m3u8 走去广告代理时，代理路由打开失败或开播停滞后**没有直连回退**——非采集的代理播放有，采集被排除在外（`_retryDirectOnError` 对 cmsHls 为假、打开失败直接抛错），iOS 最多换 MPV 内核重试同一条代理路由，然后就报失败。代理或上游一抖，采集整片不能播。

修复（播放优先于去广告）：

- 采集代理路由打开失败 → 自动回退原始 m3u8 直连（请求头保留，广告可能回来，能播优先）。
- 开播后停滞/出错 → 同样回退直连；iOS 先换 MPV 内核重试过滤路由（保去广告与鉴权路由），第二次停滞再直连。
- 测速探针恢复延后 8 秒 → 15 秒，不再压进采集开播看门狗（12 秒）的判定窗口抢 CDN。
- 去广告代理播放列表缓存 2 分钟 → 30 秒，避免缓存里签名分片地址过期后整片分片 403。

## 回归清单（逐项验证方式）

| 已修功能 | 验证方式 | 结果 |
|---|---|---|
| 采集播放 | 新增回归测试 `CMS proxy open failure falls back to the origin playlist`、`CMS proxy stall falls back to the origin playlist`；既有 `slow CMS filtering keeps the filtered route through startup`、`iOS CMS fallback keeps the authenticated HLS route`、`a stalled CMS start tries the same episode on the standby line` 全量跑 | 见交付报告测试数 |
| WebDAV 各网盘中转（115/123/139/189/百度/夸克/UC） | 既有 `test/media_server_test.dart` mock 全量跑（鉴权跨域丢弃、139 策略/错误页换策略、Range 规范化、分段流式）；本版未改中转代码，代码审计确认 | 真机各网盘可播待 Jason 实测 |
| 照片翻页 | 既有 `test/dav_photo_viewer_test.dart` 全量跑；本版未改照片代码 | — |
| 音频条 | 既有 `test/dav_audio_player_test.dart` 全量跑；本版未改音频代码，且音频不持有保亮租约（审计） | — |
| 4K | 既有 `test/playback_tuning_test.dart` 全量跑；本版未改调优参数 | 真机流畅度待实测 |
| 测速播放优先 | 代码审计：探针仍每源首线路、播放开始取消、单并发后台、永不测播放中源；本版只把恢复延后到 15 秒（更让路） | — |
| 去广告 | 既有 `test/ad_block_proxy_test.dart` 全量跑；采集过滤路由优先、失败才直连（新测试锁住顺序） | — |
| TV 焦点 | 既有 tv_* 测试全量跑；本版未改焦点/遥控代码 | 真机遥控待实测 |
| Win 桌面不挡/托盘/源站行横滚 | 既有 `test/horizontal_mouse_scroll_test.dart`、`test/tray_icon_test.dart`全量跑；本版未改 Windows runner/托盘/横滚代码（审计 diff） | 真机桌面可点待实测 |
| iOS 保亮 | 新增 `test/playback_wakelock_test.dart` 引用计数/暂停释放/误关重申；真机息屏待 Jason 实测 | 待真机 |

## 平台影响

共享播放路径：iOS/安卓手机平板/TV/Windows 播放保亮与采集回退一致生效；布局、遥控、Win 格局、音频条、WebDAV 中转均不动。

## 验证边界

自动化全量测试与 analyze 见交付报告。无 iOS 真机与 Jason 采集源账号：息屏是否消失、采集能否开播以打包真机实测为准，不宣称已修好。
