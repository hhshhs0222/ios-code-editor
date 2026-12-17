import Foundation
import Combine

/// Owns the user's code files on the host side. The guest Linux only executes;
/// the source of truth always lives in the app's Documents/Code folder.
final class Workspace: ObservableObject {

    @Published private(set) var files: [String] = []
    @Published var currentFile: String = "main.sh"
    @Published var text: String = ""
    @Published private(set) var dirty: Bool = false

    private let root: URL
    private var pendingSave: DispatchWorkItem?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Code", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        seedIfNeeded()
        refresh()
        load(currentFile)
    }

    // MARK: - Files

    private func seedIfNeeded() {
        let fm = FileManager.default
        let existing = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        guard existing.isEmpty else { return }

        let main = """
        #!/bin/sh
        # 这是跑在真 Linux 内核里的脚本。
        # 点右上角的 ▶ 运行，命令会送进虚拟机执行。

        uname -a
        echo "---"
        echo "从 /proc 读出来的真实内核信息："
        cat /proc/version
        echo "---"
        for i in 1 2 3; do
            echo "计数 $i"
        done
        """
        let c = """
        #include <stdio.h>

        int main(void) {
            printf("hello from %s\\n", "linux");
            return 0;
        }
        """
        let readme = """
        # iOS 代码编辑器

        - 左侧是文件列表，点 ▶ 把当前文件送进虚拟机运行。
        - 底部终端可以自己敲命令，这是真正的 Alpine Linux。
        - `apk add python3` 可以装解释器（需要网络，第一次会慢）。

        uname -a
        cat /etc/os-release
        """
        try? main.write(to: root.appendingPathComponent("main.sh"), atomically: true, encoding: .utf8)
        try? c.write(to: root.appendingPathComponent("hello.c"), atomically: true, encoding: .utf8)
        try? readme.write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    }

    func refresh() {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        files = names
            .filter { !$0.hasPrefix(".") }
            .sorted { a, b in
                if a == "README.md" { return false }
                if b == "README.md" { return true }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
    }

    func load(_ name: String) {
        flush()
        currentFile = name
        let url = root.appendingPathComponent(name)
        text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        dirty = false
    }

    func updateText(_ newValue: String) {
        guard newValue != text else { return }
        text = newValue
        dirty = true
        scheduleSave()
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func flush() {
        guard dirty else { return }
        let url = root.appendingPathComponent(currentFile)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        dirty = false
    }

    func createFile(named rawName: String) -> String? {
        var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return nil }
        if name.contains("/") { return nil }
        if !name.contains(".") { name += ".sh" }
        let url = root.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return nil }
        let ok = FileManager.default.createFile(atPath: url.path, contents: Data("#!/bin/sh\n\n".utf8))
        guard ok else { return nil }
        refresh()
        load(name)
        return name
    }

    func delete(_ name: String) {
        guard name != currentFile else { return }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        refresh()
    }

    func rename(_ name: String, to newName: String) -> Bool {
        var target = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if target.isEmpty || target.contains("/") { return false }
        if !target.contains("."), let dot = name.lastIndex(of: ".") {
            target += String(name[dot...])
        }
        let from = root.appendingPathComponent(name)
        let to = root.appendingPathComponent(target)
        if FileManager.default.fileExists(atPath: to.path) { return false }
        do {
            try FileManager.default.moveItem(at: from, to: to)
            if currentFile == name { currentFile = target }
            refresh()
            return true
        } catch {
            return false
        }
    }

    var currentURL: URL { root.appendingPathComponent(currentFile) }
}
