# 我的领克 03（iPhone 只读车况版 v0.1）

2023 款领克 03 自用原生 App。路线：先只读车况跑通，再攻远程控车。

## 现在能做什么

- 原生 SwiftUI 界面：油量/续航/里程、胎压、门锁车窗、停车位置、12V 电压、保养剩余等车况卡片
- 登录页与设置页：凭据和签名参数只存本机钥匙串
- 阿里云 X-Ca 网关签名器已按公开资料实现（HMAC-SHA256）
- 控车按钮（锁车/解锁/启动/空调）已预留，第二阶段接通

## 还没接通（重要）

车况数据目前是**演示数据**。公开资料里国内领克车况接口只确认了登录端点
（`POST app-services.lynkco.com.cn/auth/login/mobileCodeLogin`）、续期端点
（`/auth/login/refresh`）和 X-Ca 签名方式；短信发送端点、登录请求体字段、
车辆列表/车况端点、车辆接口签名算法、原始字段名都没有公开。
下一步是在车主自己设备上抓包分析官方 App 后补齐，凭据只留本机，不要外发。

## 云端打包并自签（无需电脑）

1. 代码推送到 GitHub 后，Actions 的云端 Mac 会自动编译未签名 IPA
   （工作流 `.github/workflows/build-lynk03.yml`，产物名 `Lynk03-unsigned-ipa`）
2. 在 GitHub 仓库的 Actions 页面下载产物，解压得到 `Lynk03-unsigned.ipa`
3. 用自己的证书自签安装到 iPhone（Bundle ID 是 `com.zhi.lynk03`，
   和证书不匹配就在签名工具里改成证书允许的）

要求：iOS 17 及以上。

## 安全

- 手机号验证码、refreshToken、签名密钥只填在自己手机的 App 里，不要发给任何人
- 官方 App 手动重新登录可能顶掉第三方会话，登录后尽量别在官方 App 里退出重登

- v0.3：零跑风格液态玻璃四栏界面（车辆/行程/用油/功能）。
- v0.3 重新触发打包（GitHub macOS 容量不足重试）。
