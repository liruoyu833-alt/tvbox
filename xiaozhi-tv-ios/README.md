# 小智多屏

v1.5.5 修车机屏幕转正：v1.5.4 只 put user_rotation 0 实测连上后屏幕仍颠倒，疑自动旋转开着被重力感应翻回去。转正序列改为读原值→settings put system accelerometer_rotation 0→user_rotation 0→读回两值+dumpsys display/window 的 rotation 行记诊断（连接成功/拉起接收端后/强停接收端后/打开应用后/视频投屏后/手动转正同一序列，读回非 0/0 整套补一次；本版不盲目改 user_rotation 2）。首页与遥控页「屏幕转正」下加「恢复自动旋转」小按钮（accelerometer_rotation 1）并说明锁方向后竖屏应用可能不再自动转。投屏引导改进：接收端卡片显示「OsnPlay（CarPlay 接收端）」等名称并说明这就是匹配软件不用再装，拉起后投屏页分步引导蓝牙配对→设置→通用→CarPlay 车载选车机，说明 CarPlay 是车载界面非整屏镜像、无线 CarPlay 占用 WiFi 可能断 ADB 属正常；不自动安装任何接收端。

v1.5.4 修车机三 bug：①投屏后屏幕 180° 颠倒——全工程去掉 monkey 启动（打开应用/拉起镜像接收端改解析 launcher component 后 am start -n，解析不到明说不 fallback），连接成功/拉起接收端后/强停接收端后/打开应用后/视频投屏后自动 settings put system user_rotation 0 并读回记诊断，首页与遥控页加「屏幕转正」手动按钮。②应用只显示包名——分类改 pm list packages -3/-s 准确区分（com.android.settings 不再误标第三方）；应用名先显示列表再异步补：dumpsys label → 拉第三方 base.apk（≤30MB）解析 manifest label 与 resources.arsc 的 @string 引用 → 内置对照表兜底并标注，真实名缓存本地；主标题应用名、副标题包名+分类，搜索匹配名与包名。③应用操作按钮偏左——展开区改 3+2 等宽网格铺满卡片，键盘 chips 同样等宽。

雷鸟鹤6 Ultra / TCL T-Cast 局域网多屏互动替代（无广告），iPhone 自签版。
电视模式协议：TCP 6553，159 握手，算法1 AES-128-CBC。功能：设备搜索、遥控、投屏（图片/视频/音乐/文档/链接）、截屏、应用管理/推送、WOL。
手机镜像走系统 AirPlay；网盘投屏用链接投屏替代。

v1.5 新增车机模式（同一 IPA 顶部切换，记住上次模式）：iPhone 内置 ADB 客户端直连领克 03 OSN 车机无线 ADB（TCP 5555，RSA 密钥只存 Keychain，首次需车机屏幕授权）。功能：扫描/手动 IP、遥控按键、触控板、车机画面预览、键盘输入（ASCII）、截屏、应用管理（打开/强停/清缓存/清数据/卸载）、APK 推送安装、深度清理、视频链接投屏（自动/浏览器/播放器+历史+播放控制）、手机镜像接收端自动检测与拉起（ADB 本身不能镜像，需车机已有 AirPlay/CarPlay 接收端，不自动安装）。前提：车机先开启无线 ADB，手机与车机同一局域网。

v1.5.1 修复车机首测连接诊断：IP 输入自动剥离 :5555/全角冒号并校验 IPv4，显示手机 WiFi IP 与网段，198.18 保留网段/回环/链路本地/跨网段明确警告，非法地址/连接被拒/超时无响应/等待授权分开提示，扫描优先探网关 .1（手机连车机热点时车机即网关，如 192.168.15.1，IP 看 iPhone 无线局域网当前热点的「路由器」地址；填网关仍超时指向无线 ADB 未对外开放/热点接口未监听，引导应用管家实验室临时开启后重连），无结果区分无线 ADB 未对外开放与热点接口未监听并提示去应用管家「实验室」开启；车机页底部留白加大、状态不重复显示。

v1.5.2 修复车机 ADB 握手：实测 TCP 连上 198.18.34.15:5555、CNXN 后约 3 秒被车机关闭且未收到 AUTH；一次连接内自动依次试 A dadb 式 legacy version+1MiB maxdata+features 分号 banner（甲壳虫已实测连通该车机）、B 当前 version+空 banner、C legacy 小 maxdata 三种 CNXN 策略，收到 AUTH/CNXN 立即锁定，等待授权给足 75 秒；诊断日志记录每种策略的 version/maxdata/banner、TCP ready 与关闭耗时、收到字节、首帧与未知帧头 hex，状态区分 CNXN 后被关闭（未收到 AUTH）。车机已永久开启 ADB 时该现象更可能是 adbd 协议兼容或过滤，文案不再以未开启无线 ADB 为首要原因。

v1.5.3 修复车机 ADB 路由：v1.5.2 实测三种 CNXN 策略全部约 3.5 秒被关闭、收到 0 字节；手机 IP 192.168.15.3、目标 198.18.34.15 不在 WiFi 子网内，怀疑 iOS 默认路由走蜂窝/默认路径致数据黑洞。车机连接与扫描 probe 强制 requiredInterfaceType=.wifi 并禁用蜂窝（电视模式连接不动），诊断日志记录每次尝试的 currentPath 接口类型与本地/远端 endpoint（TCP ready、waiting、失败时各一行），路径非 WiFi 时状态明说，强制 WiFi 后 waiting 超过 4 秒直接提示确认已连车机热点且 WiFi 图标在；连接失败卡改为每种策略一行短汇总（策略+耗时+收到字节+路径+结论），详细日志仍可复制。
