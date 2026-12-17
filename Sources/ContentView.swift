import SwiftUI

struct ContentView: View {
    @EnvironmentObject var qemu: QEMUController
    @StateObject private var workspace = Workspace()

    @State private var prompt: PromptKind?
    @State private var promptText = ""
    @State private var terminalVisible = true

    private enum PromptKind: Identifiable {
        case create
        case rename(String)

        var id: String {
            switch self {
            case .create: return "create"
            case .rename(let name): return "rename-" + name
            }
        }

        var title: String {
            switch self {
            case .create: return "新建文件"
            case .rename: return "重命名"
            }
        }
    }

    private var codeBinding: Binding<String> {
        Binding(get: { workspace.text }, set: { workspace.updateText($0) })
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 620
            VStack(spacing: 0) {
                header(compact: compact)
                Divider().overlay(Theme.stroke)
                HStack(spacing: 0) {
                    if !compact {
                        sidebar
                            .frame(width: 186)
                        Divider().overlay(Theme.stroke)
                    }
                    VStack(spacing: 0) {
                        EditorView(text: codeBinding)
                            .background(Theme.background)
                        Divider().overlay(Theme.stroke)
                        if terminalVisible {
                            TerminalPanel()
                                .frame(height: compact ? 220 : 250)
                        }
                    }
                }
            }
        }
        .background(Theme.background)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(item: $prompt) { kind in
            promptSheet(kind)
        }
    }

    private func promptSheet(_ kind: PromptKind) -> some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 14) {
                TextField("文件名", text: $promptText)
                    .font(.system(size: 14, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(10)
                    .background(Theme.panelAlt)
                    .cornerRadius(8)
                Text("例如 note.sh、main.py")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                Spacer()
            }
            .padding(16)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { prompt = nil }
                        .foregroundColor(Theme.dim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") { commitPrompt(kind) }
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func commitPrompt(_ kind: PromptKind) {
        switch kind {
        case .create:
            _ = workspace.createFile(named: promptText)
            workspace.flush()
        case .rename(let name):
            _ = workspace.rename(name, to: promptText)
        }
        prompt = nil
        promptText = ""
    }

    private var primaryIcon: String {
        switch qemu.phase {
        case .idle: return "power"
        case .failed: return "arrow.clockwise"
        case .ready: return "play.fill"
        default: return "hourglass"
        }
    }

    private var primaryLabel: String {
        switch qemu.phase {
        case .idle: return "启动 Linux"
        case .failed: return "重试"
        case .ready: return "运行"
        case .booting: return "装载引擎"
        case .waitingForShell: return "启动中"
        }
    }

    // MARK: - Header

    private func header(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Text("iOS代码编辑器")
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.text)

            if compact {
                Menu {
                    ForEach(workspace.files, id: \.self) { name in
                        Button(name) {
                            workspace.flush()
                            workspace.load(name)
                        }
                    }
                    Divider()
                    Button("新建文件") {
                        promptText = ""
                        prompt = .create
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(workspace.currentFile)
                            .font(.system(size: 11, design: .monospaced))
                        Image(systemName: "chevron.down").font(.system(size: 8))
                    }
                    .foregroundColor(Theme.dim)
                }
            } else {
                Text(workspace.currentFile + (workspace.dirty ? " •" : ""))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Theme.dim)
            }

            Spacer()

            Button {
                terminalVisible.toggle()
            } label: {
                Image(systemName: terminalVisible ? "terminal.fill" : "terminal")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.dim)
            }
            .buttonStyle(.plain)

            Button {
                workspace.flush()
                switch qemu.phase {
                case .idle, .failed:
                    qemu.boot()
                case .ready:
                    qemu.run(code: workspace.text, fileName: workspace.currentFile)
                default:
                    break
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: primaryIcon).font(.system(size: 11))
                    Text(primaryLabel).font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(qemu.phase == .ready ? Theme.accent.opacity(0.18) : Theme.panelAlt)
                .foregroundColor(qemu.phase == .ready ? Theme.accent : Theme.dim)
                .cornerRadius(7)
            }
            .buttonStyle(.plain)
            .disabled(qemu.phase == .booting || qemu.phase == .waitingForShell)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("文件")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Theme.dim)
                Spacer()
                Button {
                    promptText = ""
                    prompt = .create
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dim)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                VStack(spacing: 1) {
                    ForEach(workspace.files, id: \.self) { name in
                        fileRow(name)
                    }
                }
                .padding(.horizontal, 6)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 4) {
                Text("内核")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Theme.dim)
                Text(qemu.jitAvailable ? "TCG + JIT" : "TCG split-wx")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(qemu.jitAvailable ? Theme.accent : Theme.warn)
            }
            .padding(12)
        }
        .background(Theme.panel)
    }

    private func fileRow(_ name: String) -> some View {
        let selected = name == workspace.currentFile
        return Button {
            workspace.flush()
            workspace.load(name)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon(for: name))
                    .font(.system(size: 10))
                    .foregroundColor(selected ? Theme.accent : Theme.dim)
                Text(name)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(selected ? Theme.text : Theme.dim)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(selected ? Theme.panelAlt : Color.clear)
            .cornerRadius(5)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("重命名") {
                promptText = name
                prompt = .rename(name)
            }
            Button("删除", role: .destructive) {
                workspace.delete(name)
            }
        }
    }

    private func icon(for name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "sh", "zsh": return "terminal"
        case "c", "h", "m": return "chevron.left.forwardslash.chevron.right"
        case "py": return "chevron.left.forwardslash.chevron.right"
        case "js", "ts": return "curlybraces"
        case "md": return "doc.text"
        default: return "doc"
        }
    }
}
