# 小智门锁 iOS 版（第三版 2.1）

九邻 S18FV 智能锁的个人 App，走涂鸦官方云 API（中国数据中心 openapi.tuyacn.com）。
液态玻璃界面（iOS 26 glassEffect，低版本降级毛玻璃），无第三方依赖。

## 使用
1. 自签安装后打开「设置」，填涂鸦开发者平台「小智门锁」项目的 Access ID、Access Secret 和设备列表里的 Device ID，保存（只存本机 Keychain，界面打码显示，可截图）。
2. 到「诊断」页跑一键诊断，逐项实测 token、设备详情、DP、开门/告警记录、远程开锁方式、WebRTC 配置、HLS/RTSP 取流，返回 JSON 已打码。
3. 首页看在线状态、电量、DP 和开门记录；远程开锁走官方免密开门接口，二次确认，绝不自动开锁。
4. 视频页取 HLS 地址，第三版经代理拦截清单/密钥/分片并补 signInfo 后用 AVPlayer 播放猫眼画面（带 uid 取流遇 rtc server busy 自动重试）；对讲 WebRTC 配置实测不支持（115029），门铃推送待后续。

## 已核实的官方端点（出处）
- 取 token `GET /v1.0/token?grant_type=1`：https://developer.tuya.com/cn/docs/iot/guide?id=Ka5olkhxcwnro
- 签名 HMAC-SHA256：https://developer.tuya.com/cn/docs/iot/new-singnature?id=Kbw0q34cs2e5g
- 设备详情新版 `GET /v2.0/cloud/thing/{device_id}`：https://developer.tuya.com/cn/docs/cloud/3829469013?id=Kcp2l2v9wma0m
- 设备详情旧版 `GET /v1.0/devices/{device_id}`：https://developer.tuya.com/cn/docs/archived-documents/aaed54c509?id=Kd9d5jc76leu0
- 状态 DP `GET /v1.0/iot-03/devices/{device_id}/status`：https://developer.tuya.com/cn/docs/cloud/1ef1a3044b?id=Kconf2usgnfwo
- 开门/告警记录 `GET /v1.1/devices/{device_id}/door-lock/open-logs|alarm-logs`：https://developer.tuya.com/cn/docs/cloud/doorlock-api-record?id=Kbe2o4dci8roa
- 密码票据/临时密码：https://developer.tuya.com/cn/docs/cloud/doorlock-api-password?id=Kbe2nztqcoapu
- 免密开门 `POST /v1.0/devices/{device_id}/door-lock/password-free/open-door`、开锁方式查询：https://developer.tuya.com/en/docs/cloud/doorlock-api-remoteopen?id=Kbe2nm6j9hcsj
- WebRTC 配置 `GET /v1.0/devices/{device_id}/webrtc-configs`：https://developer.tuya.com/cn/docs/cloud/96c3154b0d?id=Kam7q5rz91dml
- HLS/RTSP 取流 `POST /v1.0/devices/{device_id}/stream/actions/allocate`：https://developer.tuya.com/cn/docs/cloud/2ccd66883c?id=Kam7q5a9ug8b1

## 待验证
- S18FV 的 category 与 DP 集、supports_webrtc、免密开门是否受理——以诊断页实测为准。
- 临时密码创建：ticket_key 解密细节（编码/padding）官方未写明，第一版未做。
- 对讲、门铃推送：待 WebRTC 信令路线确认后再做。

## 打包
GitHub Actions workflow `build-xiaozhi-lock.yml`（macos-26），推 `xiaozhi-lock-ios/**` 自动打包未签名 IPA（工件 XiaozhiLock-unsigned-ipa），自签安装。
- 视频云存储 5 接口索引：https://developer.tuya.com/en/docs/cloud/video-cloud-storage?id=Kaiuydzbyo2g1 （定位 IPC，门锁适用性未承诺，诊断第 11/12 项实测开关与时间线）
- 云存储时间线 `GET /v1.0/users/{uid}/devices/{device_id}/storage/stream/timeline`：https://developer.tuya.com/en/docs/cloud/cb46148a38?id=Kahc78myfpv0p
- 云存储开关查询 `POST /v1.0/cloud/ipc/{device_id}/storage/switch/status/query`：https://developer.tuya.com/en/docs/cloud/1d5afc66a7?id=Keh3635ppipu5
- 门锁相册 `GET /v1.0/smart-lock/devices/{device_id}/albums-media`（legacy）：https://developer.tuya.com/en/docs/legacy-reference-of-cloud-service-apis/doorlock-api-photovideos?id=Kcojq99nwzuav
- 云存储 HLS 回放强制 callback 回调取密钥，纯手机 App 缺回调服务，第一版只预留事件录像入口、不承诺可播；套餐剩余时长无官方云接口。
- 第四版 v2.2：猫眼改本地 HTTP 服务轮询清单+AES 解密托管明文 HLS；通透玻璃+背景预设/自定义色；开关门记录标注开门/锁门（锁门合并上报日志 lock_record）；手绘锁去左竖线、把手收短对齐。
- 第四版打包排队重试记录：macos-26 队列多次超时取消，非代码失败。
- 2026-12-30 用户批准重新触发第四版打包（macos-26 排队超时后重试）。
- 第五版 v2.3：猫眼改自研 TS 解复用+H.264 显示层（第四版 AVPlayer 时间前进仍黑屏 -12971），分片 IV 候选同步占比验证；关门记录改不带 codes 全量上报日志合并+诊断第 15 项上报日志探针；玻璃再透（光晕饱和拉高、描边更亮、阴影减淡）。

- 第六版 v2.4：对齐智能生活功能——门已关/门已开状态、相册/日志/通知三页签、临时密码创建/列表/删除（password-ticket AES-256-ECB 解票据+AES-128-ECB 加密 7 位密码）、成员只读列表、智能联动场景列表/触发、锁设置（远程开锁开关+指令集 DP 开关）、视频截图存相册/时间戳/长按开锁；关锁记录试 operateRecords close_record 候选路径，诊断增第 16 项功能接口探针。
- 打包抢机器触发 2（同一份第六版 v2.4 最终代码）
- 打包抢机器触发 3（同一份第六版 v2.4 最终代码）
- 第六版 v2.4 编译失败定位中（build.sh 输出 error 注释）
- 第六版 v2.4 编译修复：TuyaClient aesECB 独占访问冲突（out.count 改 data.count+块长），用户要求重新提交两版抢机器。
- 第六版 v2.4 重新提交触发 2（同一份修复后代码抢机器）。
- 第七版 v2.5：视频改 VideoToolbox 硬解（按 DTS 顺序送帧、首帧亮度探针、16:9 画面区、截图用像素帧）；关锁记录改解析 door-lock/records 并去重合并（operate-records 1108 不存在、report-logs 28841101 未开通已注明）；相册封面按官方 AES/CBC 文件头格式解密、事件类型补全；成员 501/联动 1106 改明确说明并试 codes 子集；lock_motor_state 等状态量改只读、永不下发；临时密码补 type=0。
- 第七版 v2.5 打包触发 2（同一份最终代码抢机器）。
- 第八版 v2.6：第七版实测猫眼帧本身纯黑（VT解312帧亮度0.4）——取流前按官方低功耗唤醒写法下发 wireless_awake=true×3 并轮询状态，亮度探针持续监测，黑帧自动逐招换取流方式（HLS带uid重试→RTSP同管线解码→关隐私+HLS→RTSP无uid，上限4招，诊断逐招记录）；相册事件加详情页（mediaPath/mediaKey 视频 AES/CBC 解密本地播放、大图、180°方向修正）；日志页告警/开门子页签修复（此前写死禁用）。
- 第八版 v2.6 打包触发 2（同一份最终代码抢机器）。
- 第九版 v2.7：第八版 4 招全黑（wireless_awake 本锁 2008 不支持、带 uid 恒 115001、无 uid HLS 纯黑、RTSP DESCRIBE 401）——RTSP 改 Digest 鉴权（官方地址带 userinfo echo:密码，解析 WWW-Authenticate 重试 DESCRIBE/SETUP/PLAY，allocate 返回字段/地址结构打码诊断）；DP 探针只下发指令集列出且官方可写的视频 DP（video_request_realtime/doorbell 官方仅上报不下发）；allocate type 大写变体探针；全黑时诊断给结论与 SDK 下一步路线；相册方向改顺时针 90° 烘焙像素（180° 后人横躺头朝东）。
- 第九版 v2.7 打包触发 2（同一份最终代码抢机器）。
- 第九版 v2.7 编译修复后打包触发 2（同一份最终代码抢机器）。
- 第十版 v2.8：第九版实测封面方向已正、RTSP Digest 已过 DESCRIBE（rtsps:443 TLS echo），卡 SETUP 400——病根 target 把轨道段拼在 ?signInfo 后。改轨道段插 query 前，SETUP 多候选 target 逐个试（带/不带 query、Content-Base、SDP 绝对地址），诊断打印 SDP 摘要与 SETUP 请求行（打码）；Digest 每请求按实际 URI 重算。
- 第十版 v2.8 打包触发 2（同一份最终代码抢机器）。
- 第十版 v2.8 打包触发 3（同一份最终代码抢机器，用户要求再提交两版）。
- 第十版 v2.8 打包触发 4（同一份最终代码抢机器，用户要求再提交两版）。
- 第十一版 v2.9：第十版猫眼已出图（RTSP 无 uid Digest 第一招，亮度 68.9）。实时视频显示层顺时针 90° 旋转修正、容器竖屏 9:16、截图同步旋转；点画面全屏（竖屏铺满、点触退出、截图/长按开锁保留、3 分钟自动退出不恢复）。事件视频三路：相册 mediaPath（官方无分页/日期参数）+ open/alarm-logs media_infos.media_url 按时间匹配合并、相对地址拼 mediaBucket、详情竖屏解密播放；云存储 HLS 回放 callback 必填需公网回调仍断。诊断新增第 17 项事件视频探针。
- 第十一版 v2.9 打包触发 2（同一份最终代码抢机器）。
- 第十一版 v2.9 打包触发 3（同一份最终代码抢机器，用户要求再提交两版）。
- 第十一版 v2.9 打包触发 4（同一份最终代码抢机器，用户要求再提交两版）。
- 第十二版 v3.0 精简版：用户要求「只留能读画面的」。删 HLS/带 uid/DP 探针招式，只留 RTSP 无 uid Digest 一条路，15 秒无帧重新 allocate 重试最多 3 次（type 大小写交替），亮度确认出图立即锁定绝不换招（修第十一版出图后被招4弄没的 bug）；视频页文案简化，旋转/全屏/截图/长按开锁保留。事件视频探针 17 精简为一条结论，界面不再堆三路说明。
- 第十二版 v3.0 打包触发 2（同一份最终代码抢机器）。
- 第十二版 v3.0 打包触发 3（同一份最终代码抢机器）。
- 第十二版 v3.0 打包触发 4（同一份最终代码抢机器）。
<!-- 第十四版打包触发2 -->
<!-- 第十四版打包触发3 -->
<!-- 第十四版打包触发4 -->
<!-- 第十五版打包触发2 -->
<!-- 第十五版打包触发3 -->
<!-- 第十五版打包触发4 -->

- 第十六版 v3.4 紧急修复背景：第十五版根层背景被 TabView 不透明底挡住整页纯黑；改每页 .themedBackground() 自带主题背景（13 页全覆盖、全屏几何一致 push 不闪），预设/自定义/深浅恢复，图标玻璃随主题保留。
<!-- 第十六版打包触发2 -->
<!-- 第十六版打包触发3 -->
<!-- 第十六版打包触发4 -->
<!-- 第十七版打包触发2 -->
<!-- 第十七版打包触发3 -->
<!-- 第十七版打包触发4 -->
第二十版打包触发2 1798638769
第二十版打包触发3 1798638779
第二十版打包触发4 1798638787
第二十版最终打包触发2 1798638822
第二十版最终打包触发3 1798638845
第二十版最终打包触发4 1798638852
第二十一版打包触发2 1798639958
第二十一版打包触发3 1798639971
第二十一版打包触发4 1798639979
第二十一版打包触发5 1798640702
第二十一版打包触发6 1798640757
第二十二版打包触发2 1798641290
第二十二版打包触发3 1798641305
第二十二版打包触发4 1798641323
第二十三版打包触发2 1798641928
第二十三版打包触发3 1798641937
第二十三版打包触发4 1798641946
<!-- v4.2 trigger 2 -->
<!-- v4.2 trigger 3 -->
<!-- v4.2 trigger 4 -->
<!-- v4.2 trigger 5 -->
<!-- v4.2 trigger 6 -->
<!-- v4.2 trigger 7 -->
<!-- v4.2 trigger 8 -->
<!-- build trigger v4.3 #2 1798643090 -->
<!-- build trigger v4.3 #3 1798643099 -->
<!-- build trigger v4.3 #4 1798643106 -->
<!-- build trigger v4.3 #5 1798643114 -->
<!-- build trigger v4.3 #6 1798643121 -->
<!-- build trigger v4.3 #7 1798643132 -->
<!-- build trigger v4.4 #2 1798643487 -->
<!-- build trigger v4.4 #3 1798643498 -->
<!-- build trigger v4.4 #4 1798643498 -->
<!-- build trigger v4.4 #5 1798643506 -->
<!-- build trigger v4.4 #6 1798643514 -->
<!-- build trigger v4.4 #7 1798643522 -->
<!-- build trigger v4.4 #8 1798643820 -->
<!-- build trigger v4.4 #9 1798643841 -->
<!-- build trigger v4.4 #10 1798643853 -->
<!-- build trigger v4.5 #2 1798644330 -->
<!-- build trigger v4.5 #3 1798644337 -->
<!-- build trigger v4.5 #4 1798644343 -->
<!-- build trigger v4.5 #5 1798644350 -->
<!-- build trigger v4.5 #6 1798644357 -->
<!-- build trigger v4.5 #7 1798644364 -->
<!-- build trigger v4.5 #8 1798645502 -->
<!-- build trigger v4.5 #9 1798645516 -->
<!-- build trigger v4.5 #10 1798645523 -->
<!-- build trigger v4.5 #11 1798645530 -->
<!-- build trigger v4.5 #12 1798646182 -->
<!-- build trigger v4.5 #13 1798646220 -->
<!-- build trigger v4.5 #14 1798646245 -->
<!-- build trigger v4.5 #15 1798646252 -->
<!-- build trigger v4.5 #16 1798646259 -->
<!-- build trigger v4.5 #17 1798646265 -->
<!-- build trigger v4.5 #18 1798646557 -->
<!-- build trigger v4.5 #19 1798648358 -->
<!-- build trigger v4.5 #20 1798650908 -->
<!-- build trigger v4.5 #21 1798650908 -->
<!-- build trigger v4.5 #22 1798650908 -->
<!-- build trigger v4.5 #23 1798650908 -->
<!-- build trigger v4.5 #18 retry 1798650910 -->
<!-- build trigger v4.5 #19 retry 1798652710 -->
<!-- build trigger v4.5 #18 1798657131 -->
<!-- build trigger v4.5 retrigger1 1798668728 -->
<!-- build trigger v4.5 retrigger2 1798668744 -->
<!-- build trigger v4.5 retrigger3 1798668750 -->
<!-- build trigger v4.5 retrigger4 1798668756 -->
<!-- build trigger v4.5 retrigger5 1798668765 -->
<!-- build trigger v4.5 retrigger6 1798668772 -->
<!-- build trigger v4.5 retrigger7 1798668778 -->
<!-- build trigger v4.6 #2 1798668971 -->
<!-- build trigger v4.6 #3 1798668977 -->
<!-- build trigger v4.6 #4 1798668984 -->
<!-- build trigger v4.6 #5 1798668991 -->
<!-- build trigger v4.6 #6 1798669000 -->
<!-- build trigger v4.6 #7 1798669008 -->
