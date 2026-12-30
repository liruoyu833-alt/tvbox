import Foundation
import Network

/// 领克官方行车记录仪本地协议（与车机版同一套）
/// 单接收循环 + 按 msg_id 分发回包，避免多接收者抢数据
final class DVRClient {
    static let host = "192.168.42.1"
    static let dirs = ["/SD/DCIM/", "/SD/EVENT/", "/SD/CUSTOM/"]
    private var conn: NWConnection?
    private var token = 0
    private var buffer = [UInt8]()
    private let queue = DispatchQueue(label: "dvr.cmd")
    private var waiters: [Int: [(UUID, (String?) -> Void)]] = [:]
    private var connectDone = false

    func connect(completion: @escaping (Bool) -> Void) {
        conn?.cancel()
        buffer = []
        waiters = [:]
        let c = NWConnection(host: NWEndpoint.Host(Self.host),
                             port: 7878, using: .tcp)
        conn = c
        connectDone = false
        c.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state {
                guard !self.connectDone else { return }
                self.connectDone = true
                self.receiveLoop()
                self.cmd(#"{"msg_id":257,"token":0,"client_type":"phone_app"}"#) { resp in
                    if let r = resp,
                       let m = r.range(of: #""param":\s*(\d+)"#,
                                       options: .regularExpression) {
                        self.token = Int(r[m].split(separator: ":").last?
                            .trimmingCharacters(in: .whitespaces) ?? "0") ?? 0
                    }
                    let f = DateFormatter()
                    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    let now = f.string(from: Date())
                    self.cmd("{\"msg_id\":2,\"token\":\(self.token),\"type\":\"date_time\",\"param\":\"\(now)\"}",
                             timeout: 2) { _ in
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

    private func receiveLoop() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.queue.async {
                    self.buffer.append(contentsOf: data)
                    self.parseFrames()
                }
            }
            if error == nil && !isComplete { self.receiveLoop() }
        }
    }

    private func parseFrames() {
        while buffer.count >= 12 {
            // 同步到 ABBC 帧头
            if !(buffer[0] == 0x41 && buffer[1] == 0x42
                    && buffer[2] == 0x42 && buffer[3] == 0x43) {
                buffer.removeFirst()
                continue
            }
            let len = Int(buffer[8]) << 24 | Int(buffer[9]) << 16
                    | Int(buffer[10]) << 8 | Int(buffer[11])
            if len <= 0 || len > 1048576 { buffer.removeFirst(4); continue }
            guard buffer.count >= 12 + len else { return }
            let body = Array(buffer[12..<(12 + len)])
            buffer.removeFirst(12 + len)
            let text = String(bytes: body, encoding: .utf8) ?? ""
            let rid = Self.msgId(of: text)
            if rid == 7 { continue }
            if var list = waiters[rid], !list.isEmpty {
                let cb = list.removeFirst().1
                waiters[rid] = list
                cb(text)
            } else {
                for key in Array(waiters.keys) {
                    if var list = waiters[key], !list.isEmpty {
                        let cb = list.removeFirst().1
                        waiters[key] = list
                        cb(text)
                        break
                    }
                }
            }
        }
    }

    func cmd(_ json: String, timeout: Double = 10,
             completion: @escaping (String?) -> Void) {
        let expect = Self.msgId(of: json)
        queue.async {
            var done = false
            let finish: (String?) -> Void = { resp in
                self.queue.async {
                    guard !done else { return }
                    done = true
                    completion(resp)
                }
            }
            let waiterId = UUID()
            self.waiters[expect, default: []].append((waiterId, finish))
            var frame = Data("ABBC".utf8)
            frame.append(contentsOf: [0x43, 0, 0, 0])
            let body = Data(json.utf8)
            var len = UInt32(body.count).bigEndian
            frame.append(Data(bytes: &len, count: 4))
            frame.append(body)
            self.conn?.send(content: frame,
                            completion: .contentProcessed { _ in })
            self.queue.asyncAfter(deadline: .now() + timeout) {
                // 已正常收到回包就什么都不做；否则只摘掉自己这一个等待者，
                // 不能清掉同 msg_id 后来命令的等待者（切页签/开设置会变空）
                guard !done else { return }
                if var list = self.waiters[expect] {
                    list.removeAll { $0.0 == waiterId }
                    self.waiters[expect] = list
                }
                finish(nil)
            }
        }
    }

    static func msgId(of json: String) -> Int {
        guard let r = json.range(of: #""msg_id"\s*:\s*(\d+)"#,
                                 options: .regularExpression) else { return -1 }
        return Int(json[r].split(separator: ":").last?
            .trimmingCharacters(in: .whitespaces) ?? "-1") ?? -1
    }

    var lastListRaw = ""
    func listFiles(tab: Int, completion: @escaping ([String]) -> Void) {
        let msg = [1288, 1289, 1290][tab]
        var all: [String] = []
        func page(_ offset: Int) {
            cmd("{\"msg_id\":\(msg),\"token\":\(token),\"param\":\"\(offset)\"}") { resp in
                guard let r = resp else { self.lastListRaw = "无回包"; completion(all); return }
                self.lastListRaw = String(r.prefix(120))
                let names = r.components(separatedBy: "\"")
                    .filter { $0.hasSuffix(".mp4") || $0.hasSuffix(".jpg") }
                all.append(contentsOf: names)
                let sorted = Array(Set(all)).sorted(by: >)
                completion(sorted)
                if names.count >= 20 { page(offset + 20) }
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

    func action(_ msgId: Int, timeout: Double = 10, completion: @escaping (String?) -> Void) {
        cmd("{\"msg_id\":\(msgId),\"token\":\(token)}", timeout: timeout, completion: completion)
    }

    static func fileURL(tab: Int, name: String) -> URL {
        URL(string: "http://\(host)\(dirs[tab])\(name)")!
    }
    static func thumbURL(tab: Int, name: String) -> URL {
        let thm = (name as NSString).deletingPathExtension + ".thm"
        return URL(string: "http://\(host)\(dirs[tab])\(thm)")!
    }
}
