import SwiftUI

struct TerminalPanel: View {
    @EnvironmentObject var qemu: QEMUController
    @State private var input: String = ""

    private var statusColor: Color {
        switch qemu.phase {
        case .ready: return Theme.accent
        case .failed: return Theme.error
        case .idle: return Theme.dim
        default: return Theme.warn
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(qemu.phase.label)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Theme.dim)
                Spacer()
                Button {
                    qemu.clearOutput()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dim)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.panelAlt)

            ScrollViewReader { proxy in
                ScrollView {
                    Text(qemu.output)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(Theme.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .id("terminal-bottom")
                }
                .background(Theme.background)
                .onChange(of: qemu.output) { _ in
                    proxy.scrollTo("terminal-bottom", anchor: .bottom)
                }
            }

            HStack(spacing: 6) {
                Text("$")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Theme.accent)
                TextField("命令", text: $input)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Theme.text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .submitLabel(.send)
                    .onSubmit(submit)
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(qemu.phase == .ready ? Theme.accent : Theme.dim)
                }
                .buttonStyle(.plain)
                .disabled(qemu.phase != .ready)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.panelAlt)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    key("Tab", "\t")
                    key("↑", "\u{1B}[A")
                    key("↓", "\u{1B}[B")
                    key("←", "\u{1B}[D")
                    key("→", "\u{1B}[C")
                    key("^C", "\u{03}")
                    key("^D", "\u{04}")
                    key("^L", "\u{0C}")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .background(Theme.panel)
        }
    }

    private func key(_ title: String, _ sequence: String) -> some View {
        Button {
            qemu.send(sequence)
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.text)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Theme.panelAlt)
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        guard !input.isEmpty else { return }
        qemu.send(input + "\n")
        input = ""
    }
}
