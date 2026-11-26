import Foundation

/// 以 root 身份执行：已是 root（sudo）时直接跑，否则走 osascript 管理员授权弹窗。
public enum Privilege {
    public enum PrivilegeError: Error, CustomStringConvertible {
        case failed(status: Int32, stderr: String)
        case cancelled

        public var description: String {
            switch self {
            case let .failed(status, stderr):
                let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return detail.isEmpty ? "特权命令失败（退出码 \(status)）" : "特权命令失败（退出码 \(status)）：\(detail)"
            case .cancelled:
                return "已取消管理员授权"
            }
        }
    }

    public static var isRoot: Bool { geteuid() == 0 }

    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 把字符串转成 AppleScript 字符串字面量的内容部分（不含外层引号）。
    ///
    /// AppleScript 只需要转义 `"` 和 `\`；换行等其他字符按原样放在一行字符串里是合法的，
    /// 但为了让 osascript 的 `-e` 参数保持单行，这里额外把控制字符拒掉。
    static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// 执行一个脚本文件（已生成在磁盘上，避免把复杂 shell 塞进 AppleScript 字符串）。
    /// - Parameters:
    ///   - scriptURL: 要以 root 运行的 bash 脚本
    ///   - asRoot: false 时以当前用户直接执行（用于目标本身可写的场景与测试）
    @discardableResult
    public static func runScript(_ scriptURL: URL, asRoot: Bool = true) throws -> String {
        let command = "/bin/bash \(shellQuote(scriptURL.path))"
        if !asRoot || isRoot {
            return try run(command)
        }
        let script = "do shell script \(appleScriptQuote(command)) with administrator privileges"
        return try run("/usr/bin/osascript -e \(shellQuote(script))")
    }

    private static func appleScriptQuote(_ s: String) -> String {
        "\"" + appleScriptEscape(s) + "\""
    }

    /// 以当前用户身份执行命令。
    @discardableResult
    public static func run(_ command: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", command]
        let stdout = Pipe(), stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        // 同时读取两路输出，避免大量签名诊断填满 stderr 后阻塞进程。
        var data = Data()
        var errData = Data()
        DispatchQueue.concurrentPerform(iterations: 2) { stream in
            if stream == 0 {
                data = stdout.fileHandleForReading.readDataToEndOfFile()
            } else {
                errData = stderr.fileHandleForReading.readDataToEndOfFile()
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let stderrText = String(decoding: errData, as: UTF8.self)
            // 用户在授权弹窗点了取消：osascript 退出码 1 且 stderr 为 -128 (User canceled)
            if stderrText.contains("-128") || stderrText.localizedCaseInsensitiveContains("User canceled") {
                throw PrivilegeError.cancelled
            }
            throw PrivilegeError.failed(status: process.terminationStatus, stderr: stderrText)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
