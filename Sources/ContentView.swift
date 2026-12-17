import SwiftUI

struct ContentView: View {
    @EnvironmentObject var qemu: QEMUController
    @StateObject private var workspace = Workspace()

    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var renameTarget: String?
    @State private var renameText = ""
    @State private var terminalVisible = true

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
        .onAppear { qemu.boot() }
        .alert("新建文件", isPresented: $showNewFile) {
            TextField("文件名", text: $newFileName)
            Button("创建") {
                _ = workspace.createFile(named: newFileName)
                workspace.flush()
                newFileName = ""
            }
            Button("取消", role: .cancel) { newFileName = "" }
        } message: {
            Text("例如 note.sh、main.py")
        }
        .alert("重命名", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("新名字", text: $renameText)
            Button("确定") {
                if let target = renameTarget {
                    _ = workspace.rename(target, to: renameText)
                }
                renameTarget = nil
            }
            Button("取消", role: .cancel) { renameTarget = nil }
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
                    Button("新建文件") { showNewFile = true }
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
                qemu.run(code: workspace.text, fileName: workspace.currentFile)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill").font(.system(size: 11))
                    Text("运行").font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(qemu.phase == .ready ? Theme.accent.opacity(0.18) : Theme.panelAlt)
                .foregroundColor(qemu.phase == .ready ? Theme.accent : Theme.dim)
                .cornerRadius(7)
            }
            .buttonStyle(.plain)
            .disabled(qemu.phase != .ready)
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
                    showNewFile = true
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
                renameText = name
                renameTarget = name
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
