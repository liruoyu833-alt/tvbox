import SwiftUI
import AVKit
import Photos

struct ContentView: View {
    @AppStorage("darkMode") private var darkMode = false
    @State private var tab = 0
    @State private var files: [[String]] = [[], [], []]
    @State private var status = "未连接，手机 WiFi 先连记录仪热点"
    @State private var config = ""
    @State private var playing: PlayItem?
    @State private var dragPos: CGFloat?
    @State private var liveFull = false
    @State private var obs: NSKeyValueObservation?
    @State private var capacity = ""
    @State private var confirmFormat = false
    @State private var firmware = ""
    private let client = DVRClient()
    private let tabs = ["实时画面", "普通录像", "紧急录像", "图片", "设置"]
    private let icons = ["eye.fill", "video.fill", "exclamationmark.triangle.fill",
                         "photo.fill", "gearshape.fill"]

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            LinearGradient(
                colors: darkMode
                    ? [Color(red: 0.05, green: 0.07, blue: 0.13),
                       Color(red: 0.08, green: 0.12, blue: 0.22)]
                    : [Color(red: 0.95, green: 0.97, blue: 1.0),
                       Color(red: 0.88, green: 0.92, blue: 0.98)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            VStack(spacing: 14) { header; content() }
                .padding(.horizontal, 16)
        }
    }

    var body: some View {
        TabView(selection: $tab) {
            page { Spacer(); liveView; Spacer() }
                .tabItem { Label("实时画面", systemImage: "eye.fill") }.tag(0)
            page { fileGrid(0) }
                .tabItem { Label("普通录像", systemImage: "video.fill") }.tag(1)
            page { fileGrid(1) }
                .tabItem { Label("紧急录像", systemImage: "exclamationmark.triangle.fill") }.tag(2)
            page { fileGrid(2) }
                .tabItem { Label("图片", systemImage: "photo.fill") }.tag(3)
            page { settingsList }
                .tabItem { Label("设置", systemImage: "gearshape.fill") }.tag(4)
        }
        .tint(.orange)
        .onChange(of: tab) { _, i in if i == 4 { loadConfig() } }
        .preferredColorScheme(darkMode ? .dark : .light)
        .onAppear { if let d = UserDefaults.standard.data(forKey: "cachedFiles"), let f = try? JSONDecoder().decode([[String]].self, from: d), f.count == 3 { files = f }; refresh() }
        .sheet(item: $playing) { item in
            ZStack(alignment: .bottom) {
                VideoPlayer(player: AVPlayer(url: item.url))
                    .ignoresSafeArea()
                Button {
                    saveToAlbum(url: item.url, name: item.name)
                } label: {
                    Label("保存到相册", systemImage: "square.and.arrow.down")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22).padding(.vertical, 14)
                        .background(
                            LinearGradient(colors: [.orange, .red],
                                           startPoint: .leading,
                                           endPoint: .trailing),
                            in: Capsule())
                }
                .padding(.bottom, 120)
            }
        }
    }

    private var liveView: some View {
        VStack(spacing: 14) {
            RTSPPreviewView(status: $status)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20))
            HStack(spacing: 12) {
                liveButton("抓拍", "camera.fill") { action(769) }
                liveButton("紧急录像", "exclamationmark.triangle.fill") { action(517) }
                liveButton("横屏全屏", "arrow.up.left.and.arrow.down.right") { liveFull = true }
            }
        }
        .fullScreenCover(isPresented: $liveFull) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                GeometryReader { geo in
                    RTSPPreviewView(status: $status, fill: true)
                        .frame(width: geo.size.height, height: geo.size.width)
                        .rotationEffect(.degrees(90))
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .ignoresSafeArea()
                Button {
                    liveFull = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.largeTitle).foregroundStyle(.white.opacity(0.85))
                }
                .padding(20)
            }
        }
    }

    private func liveButton(_ title: String, _ icon: String,
                            _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
        }
        .glassCard()
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(tabs[tab]).font(.custom("ZCOOLKuaiLe-Regular", size: 40))
                Text(status).font(.footnote).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                darkMode.toggle()
            } label: {
                Image(systemName: darkMode ? "sun.max.fill" : "moon.fill")
                    .font(.title3)
                    .frame(width: 46, height: 46)
            }
            .glassButton()
            Button { refresh() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.title3)
                    .frame(width: 46, height: 46)
            }
            .glassButton()
        }
        .padding(.top, 8)
    }

    private func fileGrid(_ idx: Int) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                GridItem(.flexible(), spacing: 14)],
                      spacing: 14) {
                ForEach(files[idx], id: \.self) { name in
                    VStack(alignment: .leading, spacing: 8) {
                        AsyncImage(url: DVRClient.thumbURL(tab: idx, name: name)) {
                            img in img.resizable().scaledToFill()
                        } placeholder: {
                            Color.gray.opacity(0.25)
                                .overlay(Image(systemName: "play.circle.fill")
                                    .font(.largeTitle).foregroundStyle(.white))
                        }
                        .frame(height: 104)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        Text(pretty(name)).font(.subheadline)
                    }
                    .padding(10)
                    .glassCard()
                    .onTapGesture {
                        playing = PlayItem(
                            url: DVRClient.fileURL(tab: idx, name: name),
                            name: name)
                    }
                    .contextMenu {
                        Button {
                            saveToAlbum(tab: idx, name: name)
                        } label: {
                            Label("保存到相册", systemImage: "square.and.arrow.down")
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var settingsList: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(settingDefs, id: \.0) { def in
                    Button {
                        cycle(def)
                    } label: {
                        HStack {
                            Text(def.1)
                            Spacer()
                            Text(value(def.0) ?? "未知")
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.tertiary)
                        }
                        .padding(18)
                    }
                    .buttonStyle(.plain)
                    .glassCard()
                }
                actionRow("立即抓拍", 769)
                actionRow("立即录紧急视频", 517)
                if !config.isEmpty {
                    Text(String(config.prefix(200)))
                        .font(.caption2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button {
                    client.action(100) { r in
                        DispatchQueue.main.async {
                            capacity = prettyCapacity(r ?? ""); status = "存储：" + capacity
                        }
                    }
                } label: {
                    HStack { Text("存储容量"); Spacer()
                        Text(capacity).foregroundStyle(.secondary)
                            .font(.subheadline)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.tertiary) }
                    .padding(18)
                }
                .buttonStyle(.plain).glassCard()
                Button {
                    client.action(11) { r in
                        DispatchQueue.main.async {
                            firmware = prettyFirmware(r ?? "")
                            status = "固件：" + firmware
                        }
                    }
                } label: {
                    HStack { Text("设备信息"); Spacer()
                        Text(firmware).foregroundStyle(.secondary)
                            .font(.subheadline).lineLimit(1)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.tertiary) }
                    .padding(18)
                }
                .buttonStyle(.plain).glassCard()
                Button(role: .destructive) {
                    confirmFormat = true
                } label: {
                    HStack { Spacer(); Text("格式化存储卡"); Spacer() }
                        .padding(18)
                }
                .buttonStyle(.plain).glassCard()
                .confirmationDialog("格式化会删掉全部录像，确定？",
                                    isPresented: $confirmFormat,
                                    titleVisibility: .visible) {
                    Button("确定格式化", role: .destructive) { action(4) }
                    Button("取消", role: .cancel) {}
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func action(_ msg: Int) {
        client.action(msg) { r in
            DispatchQueue.main.async {
                status = (r?.contains("\"rval\":0") ?? false)
                    ? "已执行" : "结果未知"
            }
        }
    }

    private func actionRow(_ title: String, _ msg: Int) -> some View {
        Button {
            client.action(msg) { r in
                DispatchQueue.main.async {
                    status = (r?.contains("\"rval\":0") ?? false)
                        ? "\(title) 已执行" : "\(title) 结果未知"
                }
            }
        } label: {
            HStack { Spacer(); Text(title); Spacer() }.padding(18)
        }
        .buttonStyle(.plain).glassCard()
    }

    private var tabBar: some View {
        GeometryReader { geo in
            HStack(spacing: 6) {
                ForEach(0..<5, id: \.self) { i in
                    VStack(spacing: 3) {
                        Image(systemName: icons[i])
                        Text(tabs[i]).font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(tab == i ? .white : .primary)
                    .background(tab == i
                        ? AnyShapeStyle(LinearGradient(
                            colors: [.orange, Color(red: 1, green: 0.42, blue: 0.12)],
                            startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color.clear))
                    .clipShape(Capsule())
                    .scaleEffect(dragScale(i))
                    .contentShape(Rectangle())
                }
            }
            .padding(6)
            .glassCard(corner: 32)
            .overlay(Capsule().stroke(
                LinearGradient(colors: [.white.opacity(0.9),
                                        .white.opacity(0.15),
                                        .white.opacity(0.5)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing),
                lineWidth: 1.2))
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: dragPos)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let w = geo.size.width / 5
                        let i = min(4, max(0, Int(v.location.x / w)))
                        dragPos = v.location.x / w - 0.5
                        if tab != i {
                            tab = i
                            if i == 4 { loadConfig() }
                        }
                    }
                    .onEnded { _ in dragPos = nil }
            )
        }
        .frame(height: 64)
        .padding(.bottom, 6)
    }

    private func dragScale(_ i: Int) -> CGFloat {
        guard let p = dragPos else { return 1 }
        let d = abs(CGFloat(i) - p)
        return 1 + 0.22 * max(0, 1 - d)
    }

    // MARK: - 数据

    private let settingDefs: [(String, String, [String])] = [
        ("video_resolution", "录像分辨率", ["1080P@30fps", "720P@30fps"]),
        ("video_log_duration", "分段时长", ["1minute", "3minute", "5minute"]),
        ("g_sensor_sensitity", "紧急录像灵敏度", ["low", "mid", "high"]),
        ("sound_switch", "录像录音", ["on", "off"]),
        ("record_switch", "录像开关", ["on", "off"]),
        ("wdr_switch", "宽动态 WDR", ["on", "off"]),
    ]

    @State private var autoRetry = 0
    private func refresh() {
        status = "连接记录仪中…"
        client.connect { ok in
            DispatchQueue.main.async {
                guard ok else {
                    status = "连接失败，手机 WiFi 先连记录仪热点"
                    return
                }
                status = "已连接，加载列表中…"
                client.action(1280, timeout: 1.5) { _ in
                    DispatchQueue.main.async { loadTab(0) }
                }
            }
        }
    }

    private func loadTab(_ t: Int) {
        if t >= 3 {
            if files.allSatisfy({ $0.isEmpty }) && autoRetry < 2 {
                autoRetry += 1
                status = "列表为空，自动重连重试…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { refresh() }
                return
            }
            autoRetry = 0
            loadConfig(); return
        }
        client.listFiles(tab: t) { names in
            DispatchQueue.main.async {
                files[t] = names; if let d = try? JSONEncoder().encode(files) { UserDefaults.standard.set(d, forKey: "cachedFiles") }
                status = "列表 \(t + 1)/3 共\(names.count)个 " + client.lastListRaw
                loadTab(t + 1)
            }
        }
    }

    private func loadConfig(retry: Int = 0) {
        client.config { c in
            DispatchQueue.main.async {
                if c.isEmpty && retry < 3 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        loadConfig(retry: retry + 1)
                    }
                } else if !c.isEmpty {
                    config = c
                    status = "配置已读 \(c.count)字"
                } else {
                    status = "配置读取无回包"
                }
            }
        }
    }

    private func value(_ key: String) -> String? {
        let marker = "\"" + key + "\":\""
        guard let r = config.range(of: marker) else { return nil }
        let rest = config[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private func cycle(_ def: (String, String, [String])) {
        let cur = value(def.0)
        let idx = def.2.firstIndex(of: cur ?? "") ?? -1
        let next = def.2[(idx + 1) % def.2.count]
        status = "写入 \(def.1)=\(next)…"
        client.writeSetting(key: def.0, value: next) { c in
            DispatchQueue.main.async {
                config = c
                status = "\(def.1) 当前：\(value(def.0) ?? "未知")"
            }
        }
    }

    private func prettyFirmware(_ r: String) -> String {
        func val(_ k: String) -> String {
            guard let m = r.range(of: "\"" + k + "\":\"") else { return "" }
            return String(r[m.upperBound...].prefix { $0 != "\"" })
        }
        let v = val("firm_ver")
        return v.isEmpty ? "无回应" : v
    }

    private func prettyCapacity(_ r: String) -> String {
        func num(_ key: String) -> Double {
            let marker = "\"" + key + "\":"
            guard let m = r.range(of: marker) else { return 0 }
            let digits = r[m.upperBound...].prefix { $0.isNumber }
            return Double(digits) ?? 0
        }
        let total = num("total_space") / 1024
        let free = num("free_space") / 1024
        if total == 0 { return "查不到，回应：" + String(r.prefix(80)) }
        return String(format: "总 %.1f GB，空闲 %.1f GB，已用 %.1f GB",
                      total, free, total - free)
    }

    private func saveToAlbum(tab: Int, name: String) {
        saveToAlbum(url: DVRClient.fileURL(tab: tab, name: name), name: name)
    }

    private func saveToAlbum(url: URL, name: String) {
        status = "下载中 0%…"
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(name.isEmpty ? "dvr.mp4" : name)
        try? FileManager.default.removeItem(at: dest)
        FileManager.default.createFile(atPath: dest.path, contents: nil)
        let chunk = 2 * 1024 * 1024
        let t0 = Date()
        let lock = NSLock()
        var doneBytes = 0
        var totalBytes = 0
        var failed = false
        func report() {
            lock.lock(); let d = doneBytes, t = totalBytes; lock.unlock()
            let sec = max(0.1, Date().timeIntervalSince(t0))
            let mbps = Double(d) / 1048576.0 / sec
            DispatchQueue.main.async {
                status = t > 0
                    ? String(format: "下载中 %d%% · %.1f MB/s", d * 100 / t, mbps)
                    : String(format: "下载中 · %.1f MB/s", mbps)
            }
        }
        func fetchChunk(_ offset: Int, _ retry: Int,
                        _ done: @escaping (Bool, Int) -> Void) {
            var req = URLRequest(url: url)
            req.setValue("bytes=\(offset)-\(offset + chunk - 1)",
                         forHTTPHeaderField: "Range")
            req.timeoutInterval = 30
            URLSession.shared.dataTask(with: req) { data, resp, error in
                let http = resp as? HTTPURLResponse
                guard let data, !data.isEmpty, error == nil,
                      http?.statusCode == 206 || http?.statusCode == 200 else {
                    if retry < 5 {
                        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                            fetchChunk(offset, retry + 1, done)
                        }
                    } else { done(false, 0) }
                    return
                }
                if let h = try? FileHandle(forWritingTo: dest) {
                    h.seek(toFileOffset: UInt64(offset)); h.write(data)
                    try? h.close()
                }
                var tot = 0
                if let cr = http?.value(forHTTPHeaderField: "Content-Range"),
                   let t = cr.split(separator: "/").last,
                   let n = Int(t) { tot = n }
                lock.lock(); doneBytes += data.count
                if tot > 0 { totalBytes = tot }; lock.unlock()
                report()
                done(true, tot)
            }.resume()
        }
        fetchChunk(0, 0) { ok, tot in
            guard ok, tot > chunk else {
                if ok { finishSave(dest: dest, name: name) }
                else { DispatchQueue.main.async { status = "下载失败" } }
                return
            }
            let offsets = Array(stride(from: chunk, to: tot, by: chunk))
            let group = DispatchGroup()
            let sem = DispatchSemaphore(value: 4)
            for off in offsets {
                group.enter()
                DispatchQueue.global().async {
                    sem.wait()
                    fetchChunk(off, 0) { ok2, _ in
                        if !ok2 { lock.lock(); failed = true; lock.unlock() }
                        sem.signal(); group.leave()
                    }
                }
            }
            group.notify(queue: .main) {
                status = failed ? "下载失败" : status
                if !failed { finishSave(dest: dest, name: name) }
            }
        }
    }

    private func finishSave(dest: URL, name: String) {
        let ext = (name as NSString).pathExtension.lowercased()
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { auth in
            guard auth == .authorized || auth == .limited else {
                DispatchQueue.main.async {
                    status = "没相册权限，去设置里给小智记录仪开相册"
                }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                if ext == "jpg" || ext == "jpeg" || ext == "png" {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: dest)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: dest)
                }
            } completionHandler: { ok, _ in
                DispatchQueue.main.async {
                    status = ok ? "已保存到相册" : "保存到相册失败"
                }
            }
        }
    }

    private func pretty(_ name: String) -> String {
        let parts = name.split(separator: "_")
        guard parts.count >= 3, parts[1].count == 8, parts[2].count == 6
        else { return name }
        let d = parts[1], t = parts[2]
        return "\(d.dropFirst(4).prefix(2))-\(d.suffix(2)) "
            + "\(t.prefix(2)):\(t.dropFirst(2).prefix(2)):\(t.suffix(2))"
    }
}

struct PlayItem: Identifiable {
    let id = UUID()
    let url: URL
    var name: String = ""
}

// MARK: - 液态玻璃

extension View {
    @ViewBuilder
    func glassCard(corner: CGFloat = 24) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.clear,
                             in: RoundedRectangle(cornerRadius: corner))
        } else {
            self.background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: corner))
                .overlay(RoundedRectangle(cornerRadius: corner)
                    .stroke(.white.opacity(0.35), lineWidth: 1))
        }
    }

    @ViewBuilder
    func glassButton() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Circle())
        } else {
            self.background(.ultraThinMaterial, in: Circle())
        }
    }
}
