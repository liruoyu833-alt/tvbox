import Foundation
import CryptoKit

/// 阿里云 API 网关 X-Ca 签名（领克接口使用）。
/// 签名串为 \n 连接：
/// {Method}\n{Accept}\n{Content-MD5}\n{Content-Type}\n{Date}\n
/// X-Ca-Key:...\nX-Ca-Nonce:...\nX-Ca-Signature-Method:HmacSHA256\nX-Ca-Timestamp:...\n{path}
/// 注意：网关按实际请求头的 Content-Type 重算，必须恰好是 application/json，
/// 缺失或带 ; charset=utf-8 都会 400 Invalid Signature，GET 无 body 也要带。
enum XCaSigner {
    static func sign(request: inout URLRequest, key: String, secret: String, path: String) {
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        let nonce = UUID().uuidString
        let method = request.httpMethod ?? "GET"
        let contentType = "application/json"
        let contentMD5: String
        if let body = request.httpBody, !body.isEmpty {
            contentMD5 = Data(Insecure.MD5.hash(data: body)).base64EncodedString()
        } else {
            contentMD5 = ""
        }

        let stringToSign = [
            method,
            "*/*",
            contentMD5,
            contentType,
            "", // Date（用 X-Ca-Timestamp 时为空）
            "X-Ca-Key:\(key)",
            "X-Ca-Nonce:\(nonce)",
            "X-Ca-Signature-Method:HmacSHA256",
            "X-Ca-Timestamp:\(timestamp)",
            path
        ].joined(separator: "\n")

        let mac = HMAC<SHA256>.authenticationCode(
            for: Data(stringToSign.utf8),
            using: SymmetricKey(data: Data(secret.utf8))
        )
        let signature = Data(mac).base64EncodedString()

        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if !contentMD5.isEmpty {
            request.setValue(contentMD5, forHTTPHeaderField: "Content-MD5")
        }
        request.setValue(key, forHTTPHeaderField: "X-Ca-Key")
        request.setValue(nonce, forHTTPHeaderField: "X-Ca-Nonce")
        request.setValue("HmacSHA256", forHTTPHeaderField: "X-Ca-Signature-Method")
        request.setValue(timestamp, forHTTPHeaderField: "X-Ca-Timestamp")
        request.setValue(signature, forHTTPHeaderField: "X-Ca-Signature")
        request.setValue("X-Ca-Key,X-Ca-Nonce,X-Ca-Signature-Method,X-Ca-Timestamp",
                         forHTTPHeaderField: "X-Ca-Signature-Headers")
    }
}
