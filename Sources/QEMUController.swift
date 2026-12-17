import Foundation
import Combine
import Darwin

/// Boots the embedded QEMU engine with a real Alpine aarch64 kernel and pipes
/// the guest serial console into the app over a loopback TCP chardev.
final class QEMUController: ObservableObject {

    enum Phase: Equatable {
        case idle
        case booting
        case waitingForShell
        case ready
        case failed(String)

        var label: String {
            switch self {
            case .idle: return "未启动"
            case .booting: return "装载引擎"
            case .waitingForShell: return "内核启动中"
            case .ready: return "Linux 就绪"
            case .failed: return "出错"
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var output: String = ""
    @Published private(set) var jitAvailable: Bool = MSTQemu.jitAvailable()

    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var port: UInt16 = 0
    private let sendQueue = DispatchQueue(label: "moustache.qemu.serial")
    private let maxOutput = 300_000

    /// Last lines of a log file in Documents, so a failed boot shows its reason inline.
    private func logTail(_ name: String, lines: Int) -> String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let url = docs?.appendingPathComponent(name),
              let body = try? String(contentsOf: url, encoding: .utf8), !body.isEmpty else { return "" }
        let parts = body.split(separator: "\n", omittingEmptySubsequences: false)
        return "--- \(name) ---\n" + parts.suffix(lines).joined(separator: "\n")
    }

    // MARK: - Boot

    func boot() {
        switch phase {
        case .idle, .failed:
            break
        default:
            return
        }
        guard MSTQemu.engineExists() else {
            phase = .failed("缺少 QEMU 引擎")
            appendLine("引擎文件缺失，安装包不完整。")
            return
        }

        phase = .booting
        port = UInt16.random(in: 42000...48000)
        jitAvailable = MSTQemu.jitAvailable()

        appendLine("MOUSTACHE Linux · aarch64 · 真内核")
        appendLine("引擎: TCI 解释器 · 单核 256MB · 静默内核")
        appendLine("解释执行，首次启动约 30–60 秒，看到 ready 即可输入")
        appendLine("日志: Documents/boot.log")
        appendLine("正在装载 QEMU 引擎 …")

        let ok = MSTQemu.start(withArguments: arguments()) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                DispatchQueue.main.async {
                    self.phase = .failed(error)
                    self.appendLine("引擎错误: " + error)
                    self.appendLine(self.logTail("boot.log", lines: 24))
                }
            } else {
                self.connect(attempt: 0)
            }
        }
        if !ok && phase == .booting {
            phase = .failed("引擎启动失败")
            appendLine(logTail("boot.log", lines: 24))
        }
    }

    private func arguments() -> [String] {
        let bundle = Bundle.main.bundlePath
        var a: [String] = []
        a += ["-L", bundle + "/qemu"]
        a += ["-machine", "virt,gic-version=2"]
        a += ["-cpu", "cortex-a53"]
        a += ["-smp", "1"]
        a += ["-m", "256"]
        a += ["-accel", "tcg,thread=single"]
        a += ["-display", "none"]
        a += ["-monitor", "none"]
        a += ["-chardev", "socket,id=term0,host=127.0.0.1,port=\(port),server=on,wait=off,nodelay=on"]
        a += ["-serial", "chardev:term0"]
        a += ["-kernel", bundle + "/Kernel/vmlinuz"]
        a += ["-initrd", bundle + "/Kernel/initramfs.cpio"]
        a += ["-append", "console=ttyAMA0,115200 rdinit=/init quiet loglevel=0 nosmp nowatchdog nokaslr"]
        a += ["-netdev", "user,id=n0"]
        a += ["-device", "virtio-net-device,netdev=n0"]
        return a
    }

    // MARK: - Serial link

    private func connect(attempt: Int) {
        if attempt == 0 {
            DispatchQueue.main.async { self.phase = .waitingForShell }
        }
        let delay: Double = attempt == 0 ? 0.25 : 0.25
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            if let sock = self.tryConnect() {
                self.fd = sock
                self.startReading(fd: sock)
            } else if attempt < 480 {
                self.connect(attempt: attempt + 1)
            } else {
                DispatchQueue.main.async {
                    self.phase = .failed("串口连接超时")
                    self.appendLine("\n串口连接超时。")
                }
            }
        }
    }

    private func tryConnect() -> Int32? {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return nil }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(sock, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            close(sock)
            return nil
        }
        var one: Int32 = 1
        setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
        return sock
    }

    private func startReading(fd: Int32) {
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue.global(qos: .userInitiated))
        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            var buffer = [UInt8](repeating: 0, count: 8192)
            let n = read(fd, &buffer, buffer.count)
            if n > 0 {
                let chunk = String(decoding: buffer[0..<n], as: UTF8.self)
                DispatchQueue.main.async { self.consume(chunk) }
            } else if n == 0 {
                src.cancel()
            } else if errno != EAGAIN && errno != EWOULDBLOCK {
                src.cancel()
            }
        }
        src.resume()
        source = src
    }

    private func consume(_ chunk: String) {
        var text = chunk
        if text.contains("MSTREADY") {
            text = text.replacingOccurrences(of: "MSTREADY", with: "")
            if phase != .ready {
                phase = .ready
                appendLine("· 已就绪，可以运行代码了")
            }
        }
        append(text)
    }

    private func append(_ chunk: String) {
        var next = output + chunk
        if next.count > maxOutput {
            next = String(next.suffix(maxOutput))
        }
        output = next
    }

    private func appendLine(_ line: String) {
        append(line + "\n")
    }

    // MARK: - Input

    func send(_ text: String) {
        guard fd >= 0 else { return }
        let bytes = Array(text.utf8)
        sendQueue.async { [weak self] in
            guard let self = self else { return }
            bytes.withUnsafeBufferPointer { ptr in
                guard let base = ptr.baseAddress else { return }
                var offset = 0
                while offset < ptr.count {
                    let n = write(self.fd, base + offset, ptr.count - offset)
                    if n > 0 {
                        offset += n
                    } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                        usleep(2000)
                    } else {
                        break
                    }
                }
            }
            usleep(4000)
        }
    }

    /// Sends the editor buffer into the guest (base64 chunks to stay inside the
    /// emulated UART's tolerance) and executes it there.
    func run(code: String, fileName: String) {
        guard phase == .ready else { return }
        let ext = (fileName as NSString).pathExtension.lowercased()
        let remote = ext.isEmpty ? "mst_run.sh" : "mst_run.\(ext)"
        let b64 = Data(code.utf8).base64EncodedString()
        appendLine("\n▶ 运行 \(fileName)")

        send("stty -echo\n")
        send(": > /tmp/mst.b64\n")
        var index = b64.startIndex
        while index < b64.endIndex {
            let end = b64.index(index, offsetBy: 480, limitedBy: b64.endIndex) ?? b64.endIndex
            send("printf %s '\(b64[index..<end])' >> /tmp/mst.b64\n")
            index = end
        }
        send("base64 -d /tmp/mst.b64 > /tmp/\(remote)\n")
        send("chmod +x /tmp/\(remote)\n")
        send("stty echo\n")
        switch ext {
        case "py":
            send("python3 /tmp/\(remote)\n")
        case "js":
            send("node /tmp/\(remote)\n")
        case "sh", "":
            send("sh /tmp/\(remote)\n")
        default:
            send("sh /tmp/\(remote)\n")
        }
        send("echo \"[exit $?]\"\n")
    }

    func clearOutput() {
        output = ""
    }
}
