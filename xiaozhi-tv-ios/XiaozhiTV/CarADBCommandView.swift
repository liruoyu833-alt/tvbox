import SwiftUI
import UIKit

// MARK: - ADB 命令页（车机模式）
// 手输命令走 CarModel.runUserShell 现有 shell 通道；危险命令执行前二次确认，
// 确认框紧贴执行按钮下方展开；未连接明说先连接。历史本地持久化点选回填。

enum ADBDangerCheck {
    /// 返回危险原因，nil = 只读/普通命令可直接执行。
    /// 按 ; && || | 切段逐段看首词与关键参数，只读命令（getprop/wm size/
    /// settings get/pm list/dumpsys）不误报。
    static func reason(for raw: String) -> String? {
        let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cmd.contains(">") || cmd.contains(" tee ") {
            return "命令带输出重定向/tee，会写车机文件"
        }
        let lowered = cmd.lowercased()
        for needle in ["settings put", "settings delete", "pm uninstall",
                       "pm clear", "pm disable", "mkfs"] where lowered.contains(needle) {
            return "命令包含「\(needle)」，会修改车机设置/应用/文件系统"
        }
        let segments = cmd
            .replacingOccurrences(of: "&&", with: ";")
            .replacingOccurrences(of: "||", with: ";")
            .split(whereSeparator: { $0 == ";" || $0 == "|" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for segment in segments {
            let tokens = segment.split(separator: " ").map {
                String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'\"()"))
            }.filter { !$0.isEmpty }
            guard let first = tokens.first?.lowercased() else { continue }
            let base = first.split(separator: "/").last.map(String.init) ?? first
            let args = tokens.dropFirst().map { $0.lowercased() }
            switch base {
            case "rm", "rmdir", "dd", "mkfs", "mke2fs", "format", "wipe",
                 "shred", "truncate", "mv", "cp", "ln", "chmod", "chown",
                 "mount", "umount", "insmod", "rmmod", "su", "reboot",
                 "shutdown", "poweroff", "halt", "kill", "killall",
                 "iptables", "setprop", "flash", "fastboot", "sideload":
                return "「\(base)」会修改/删除车机内容或重启车机"
            case "pm":
                if let sub = args.first,
                   ["uninstall", "clear", "disable", "disable-user",
                    "enable", "install", "trim-caches", "set-install-location",
                    "grant", "revoke", "suspend", "unsuspend"].contains(sub) {
                    return "「pm \(sub)」会改车机应用/数据"
                }
            case "settings":
                if let sub = args.first, ["put", "delete"].contains(sub) {
                    return "「settings \(sub)」会改车机系统设置"
                }
            case "cmd":
                if args.contains("uninstall") || args.contains("install") {
                    return "命令会安装/卸载车机应用"
                }
            case "am":
                if let sub = args.first,
                   ["force-stop", "kill", "kill-all", "broadcast"].contains(sub) {
                    return "「am \(sub)」会结束车机应用/进程"
                }
            case "wm":
                // wm size / wm density 无参数是只读，带参数/ reset 是改显示
                if args.count >= 2 || args.contains("reset") {
                    return "「wm \(args.joined(separator: " "))」会改车机显示尺寸/密度"
                }
            case "svc", "input", "monkey":
                return "「\(base)」会操作车机开关/模拟输入"
                    + (base == "monkey" ? "（monkey 还会让车机屏幕翻转）" : "")
            case "ip":
                if args.contains("set") || args.contains("add")
                    || args.contains("del") || args.contains("delete") {
                    return "命令会改车机网络配置"
                }
            case "route":
                if args.contains("add") || args.contains("del") {
                    return "命令会改车机路由"
                }
            case "content":
                if let sub = args.first,
                   ["insert", "update", "delete"].contains(sub) {
                    return "「content \(sub)」会改车机数据"
                }
            default:
                break
            }
        }
        return nil
    }
}

struct CarADBCommandSheet: View {
    @EnvironmentObject var car: CarModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var scheme

    @State private var command = ""
    @State private var output = ""
    @State private var resultNote = ""
    @State private var executing = false
    @State private var confirmDanger: String?   // 非 nil 时确认框贴执行按钮展开
    @State private var history: [String] =
        UserDefaults.standard.stringArray(forKey: "carADBHistory") ?? []
    @State private var copied = false

    private let timeout: TimeInterval = 30
    private let quickCommands = [
        "getprop ro.product.model",
        "wm size",
        "settings get system user_rotation",
        "pm list packages -3",
        "dumpsys window windows | grep mCurrentFocus"
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                PresetBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        SheetHeader(title: "ADB 命令")
                        if !car.connected {
                            NoctraCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("还没连接车机", systemImage: "car.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                    Text("先连接车机再执行命令。手机连车机热点后，在下方连接，或关掉本页回首页连接。")
                                        .font(.footnote).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(18)
                            }
                            CarConnectCard()
                        }
                        commandCard
                        outputCard
                        if !history.isEmpty {
                            SectionLabel(text: "历史命令（点选回填）")
                            historyCard
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 28)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presetScheme()
    }

    private var commandCard: some View {
        NoctraCard {
            VStack(alignment: .leading, spacing: 12) {
                TextField("输入车机 shell 命令，如 getprop ro.product.model",
                          text: $command, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(size: 15, design: .monospaced))
                    .padding(14)
                    .background(NT.insetBG(scheme),
                                in: RoundedRectangle(cornerRadius: 16,
                                                     style: .continuous))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onChange(of: command) { _, _ in confirmDanger = nil }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickCommands, id: \.self) { quick in
                            Button {
                                command = quick
                                confirmDanger = nil
                            } label: {
                                Text(quick)
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 14).frame(height: 38)
                                    .background(NT.chipBG(scheme),
                                                in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Button { requestExecute() } label: {
                    HStack(spacing: 8) {
                        if executing { ProgressView().tint(.white) }
                        Text(executing ? "执行中…（最多 \(Int(timeout)) 秒）"
                                       : "执行")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(executing || command
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? Color.gray : Color.blue,
                                in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(executing || command
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // 危险确认紧贴执行按钮下方展开，不飘到页面底部/顶部
                if let danger = confirmDanger {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("危险命令，确认执行？",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.red)
                        Text(danger + "。命令：")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text(command)
                            .font(.system(size: 14, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            Button("取消") {
                                withAnimation { confirmDanger = nil }
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(NT.chipBG(scheme),
                                        in: Capsule(style: .continuous))
                            Button("确认执行") {
                                withAnimation { confirmDanger = nil }
                                execute()
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(Color.red,
                                        in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .background(NT.insetBG(scheme),
                                in: RoundedRectangle(cornerRadius: 16,
                                                     style: .continuous))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Text("命令在车机 shell 里执行，超时 \(Int(timeout)) 秒会明说；输出和退出码显示在下方。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(18)
        }
    }

    private var outputCard: some View {
        NoctraCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("输出").font(.system(size: 16, weight: .semibold))
                    if !resultNote.isEmpty {
                        Text(resultNote)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    Button {
                        UIPasteboard.general.string = output
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制",
                              systemImage: "doc.on.doc")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14).frame(height: 38)
                            .background(NT.chipBG(scheme),
                                        in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(output.isEmpty)
                    Button {
                        output = ""
                        resultNote = ""
                        copied = false
                    } label: {
                        Text("清空")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 14).frame(height: 38)
                            .background(NT.chipBG(scheme),
                                        in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(output.isEmpty && resultNote.isEmpty)
                }
                ScrollView {
                    Text(output.isEmpty ? "暂无输出" : displayOutput)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(output.isEmpty
                                         ? Color.secondary : Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(minHeight: 140, maxHeight: 320)
                .padding(12)
                .background(NT.insetBG(scheme),
                            in: RoundedRectangle(cornerRadius: 16,
                                                 style: .continuous))
                if output.count > displayLimit {
                    Text("输出太长，界面只显示前 \(displayLimit) 字，复制可拿到完整输出。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(18)
        }
    }

    private let displayLimit = 60_000
    private var displayOutput: String {
        output.count > displayLimit
            ? String(output.prefix(displayLimit)) : output
    }

    private var historyCard: some View {
        NoctraCard {
            VStack(spacing: 0) {
                ForEach(history, id: \.self) { item in
                    HStack(spacing: 10) {
                        Button {
                            command = item
                            confirmDanger = nil
                        } label: {
                            Text(item)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            history.removeAll { $0 == item }
                            saveHistory()
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.red)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 8)
                    if item != history.last { Divider() }
                }
                Button("清空历史") {
                    history = []
                    saveHistory()
                }
                .font(.system(size: 14)).foregroundStyle(.red)
                .frame(maxWidth: .infinity).frame(height: 42)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private func requestExecute() {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !executing else { return }
        guard car.connected else {
            output = "还没连接车机，先连接车机再执行命令。"
            resultNote = "未执行"
            return
        }
        if let danger = ADBDangerCheck.reason(for: cmd) {
            withAnimation { confirmDanger = danger }
            return
        }
        execute()
    }

    private func execute() {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !executing else { return }
        executing = true
        copied = false
        resultNote = "执行中…"
        history.removeAll { $0 == cmd }
        history.insert(cmd, at: 0)
        if history.count > 30 { history = Array(history.prefix(30)) }
        saveHistory()
        Task {
            do {
                let result = try await car.runUserShell(cmd, timeout: timeout)
                await MainActor.run {
                    executing = false
                    output = result.output.isEmpty
                        ? "（命令无输出）" : result.output
                    if result.timedOut {
                        resultNote = "超时 \(Int(timeout)) 秒 · "
                            + String(format: "%.1f 秒", result.duration)
                    } else {
                        resultNote = "exit=\(result.exitCode.map { String($0) } ?? "?") · "
                            + String(format: "%.1f 秒", result.duration)
                    }
                }
            } catch {
                await MainActor.run {
                    executing = false
                    output = "执行失败：\(error.localizedDescription)"
                    resultNote = "失败"
                }
            }
        }
    }

    private func saveHistory() {
        UserDefaults.standard.set(history, forKey: "carADBHistory")
    }
}
