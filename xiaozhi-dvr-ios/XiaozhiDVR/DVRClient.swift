import Foundation
import Network

/// 领克官方行车记录仪本地协议（与车机版小智记录仪同一套）
/// 7878 控制口：帧 = "ABBC" + 4字节 + 4字节大端JSON长度 + JSON
final class DVRClient {
    static let host = "192.168.42.1"
    static let dirs = ["/SD/DCIM/", "/SD/EVENT/", "/SD/CUSTOM/"]
    private var conn: NWConnection?
    private var token = 0
    private var buffer = Data()
    // 同一条连接上命令必须串行：并行发会让回包串到别的请求上
    private let queue = DispatchQueue(label: "dvr.cmd")
    private var pending: [(String, Double, (String?) -> Void)] = []
    private var busy = false
    private var connectDone = false

    func connect(completion: @escaping (Bool) -> Void) {
        let c = NWConnection(host: NWEndpoint.Host(Self.host),
                             port: 7878, using: .tcp)
        conn = c
        connectDone = false
        c.stateUpdateHandler = { state in
            if case .ready = state {
                guard !self.connectDone else { return }
                self.connectDone = true
                self.cmd(#"{"msg_id":257,"token":0}"#) { resp in
                    if let r = resp,
                       let m = r.range(of: #""param":\s*(\d+)"#,
                                       options: .regularExpression) {
                        self.token = Int(r[m].split(separator: ":").last?
                            .trimmingCharacters(in: .whitespaces) ?? "0") ?? 0
                    }
                    // 连接即校时
                    let f = DateFormatter()
                    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    let now = f.string(from: Date())
                    self.cmd("{\"msg_id\":2,\"token\":\(self.token),\"type\":\"date_time\",\"param\":\"\(now)\"}") { _ in
                        completion(self.token != 0)
                    }
                }
            } else if case .failed = state {
                guard !self.connectDone else { return }
                self.connectDone = true
                completion(false)
            }
        }
        c.start(queue: .global())
    }

    func cmd(_ json: String, timeout: Double = 15,
             completion: @escaping (String?) -> Void) {
        queue.async {
            self.pending.append((json, timeout, completion))
            self.pump()
        }
    }

    private func pump() {
        guard !busy, !pending.isEmpty else { return }
        busy = true
        let (json, timeout, completion) = pending.removeFirst()
        send(json, timeout: timeout) { resp in
            self.queue.async {
                self.busy = false
                completion(resp)
                self.pump()
            }
        }
    }

    private func send(_ json: String, timeout: Double, completion: @escaping (String?) -> Void) {
        guard let conn else { completion(nil); return }
        var frame = Data("ABBC".utf8)
        frame.append(contentsOf: [0x43, 0, 0, 0])
        let body = Data(json.utf8)
        var len = UInt32(body.count).bigEndian
        frame.append(Data(bytes: &len, count: 4))
        frame.append(body)
        // 有些写入设备不回 ack：3秒没回应就当已发送，靠回读确认
        var done = false
        let finish: (String?) -> Void = { resp in
            guard !done else { return }
            done = true
            completion(resp)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(nil) }
        conn.send(content: frame, completion: .contentProcessed { _ in
            self.readFrame(expect: Self.msgId(of: json), completion: finish)
        })
    }

    static func msgId(of json: String) -> Int {
        guard let r = json.range(of: #""msg_id"\s*:\s*(\d+)"#,
                                 options: .regularExpression) else { return -1 }
        return Int(json[r].split(separator: ":").last?
            .trimmingCharacters(in: .whitespaces) ?? "-1") ?? -1
    }

    private func readFrame(expect: Int, completion: @escaping (String?) -> Void) {
        guard let conn else { completion(nil); return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            data, _, isComplete, error in
            if error != nil || (isComplete && (data == nil || data!.isEmpty)) {
                completion(nil)
                return
            }
            if let data { self.buffer.append(data) }
            // 解析完整帧，跳过 msg_id=7 推送
            while self.buffer.count >= 12 {
                let lenBytes = [UInt8](self.buffer[8..<12])
                let len = Int(UInt32(lenBytes[0]) << 24 | UInt32(lenBytes[1]) << 16
                              | UInt32(lenBytes[2]) << 8 | UInt32(lenBytes[3]))
                guard self.buffer.count >= 12 + len else { break }
                let body = self.buffer.subdata(in: 12..<(12 + len))
                self.buffer.removeSubrange(0..<(12 + len))
                let text = String(data: body, encoding: .utf8) ?? ""
                let rid = Self.msgId(of: text)
                if rid == 7 { continue }
                if expect > 0 && rid != expect { continue }
                completion(text)
                return
            }
            self.readFrame(expect: expect, completion: completion)
        }
    }

    func listFiles(tab: Int, completion: @escaping ([String]) -> Void) {
        let msg = [1288, 1289, 1290][tab]
        var all: [String] = []
        func page(_ offset: Int) {
            cmd("{\"msg_id\":\(msg),\"token\":\(token),\"param\":\"\(offset)\"}") { resp in
                guard let r = resp else { completion(all); return }
                let names = r.components(separatedBy: "\"")
                    .filter { $0.hasSuffix(".mp4") || $0.hasSuffix(".jpg") }
                all.append(contentsOf: names)
                if names.count >= 20 { page(offset + 20) } else { completion(all) }
            }
        }
        page(0)
    }

    func config(completion: @escaping (String) -> Void) {
        cmd("{\"msg_id\":3,\"token\":\(token)}") { completion($0 ?? "") }
    }

    func writeSetting(key: String, value: String,
                      completion: @escaping (String) -> Void) {
        cmd("{\"msg_id\":2,\"token\":\(token),\"type\":\"\(key)\",\"param\":\"\(value)\"}",
            timeout: 3) { _ in
            self.config(completion: completion)
        }
    }

    func action(_ msgId: Int, completion: @escaping (String?) -> Void) {
        cmd("{\"msg_id\":\(msgId),\"token\":\(token)}", completion: completion)
    }

    static func fileURL(tab: Int, name: String) -> URL {
        URL(string: "http://\(host)\(dirs[tab])\(name)")!
    }
    static func thumbURL(tab: Int, name: String) -> URL {
        let thm = (name as NSString).deletingPathExtension + ".thm"
        return URL(string: "http://\(host)\(dirs[tab])\(thm)")!
    }
}
