import Foundation

/// 安全写入：同目录临时文件 → 校验 → 恢复属主/权限 → 原子重命名。
///
/// 不直接用 `cp -f`：macOS 的 `cp -f` 是"先删除目标再新建"，会丢失目标原有的
/// 属主/权限（Adobe 的资源是 root:admin 755，会变成 root:wheel 644），
/// 且删除成功、写入失败时原文件已经没了。
/// 这里保证：任何一步失败，目标文件保持原样；所有失败都会以非零退出码上报。
public enum SafeWriter {
    public enum WriterError: Error, CustomStringConvertible {
        case targetMissing(String)

        public var description: String {
            switch self {
            case let .targetMissing(path): return "目标文件不存在：\(path)"
            }
        }
    }

    public struct Copy {
        /// 已生成好的新文件（staging）。
        public let source: URL
        /// 要被替换的文件。
        public let target: URL

        public init(source: URL, target: URL) {
            self.source = source
            self.target = target
        }
    }

    /// staging 文件名：用变体 id 生成，避免不同目录下的同名文件互相覆盖。
    public static func stagingName(for variant: SplashVariant) -> String {
        let safe = variant.id.replacingOccurrences(of: "/", with: "_")
        return "\(safe).png"
    }

    /// 生成一个自包含的 bash 脚本，以 root 身份执行时完成：
    /// 逐个安全替换 `copies`，全部成功后再执行 `afterAll`（如重签）。
    ///
    /// 这样设计的原因：提权走 osascript，AppleScript 字符串里转义复杂 shell 很脆弱；
    /// 把逻辑放进脚本文件，osascript 那层只需处理一个简单路径。
    public static func makeScript(copies: [Copy], afterAll: [String], scriptURL: URL) throws {
        var lines: [String] = [
            "#!/bin/bash",
            "# 由 pspe 生成：安全替换文件，全部成功后再做后续步骤。",
            "set -u",
            "",
            "_pspe_fail() { echo \"pspe: $1\" >&2; exit 1; }",
            "",
        ]

        for (i, copy) in copies.enumerated() {
            let src = Privilege.shellQuote(copy.source.path)
            let dst = Privilege.shellQuote(copy.target.path)
            let tmp = Privilege.shellQuote(copy.target.path + ".pspe-tmp-\(i)")
            let meta = Privilege.shellQuote(copy.target.path + ".pspe-tmp-\(i).meta")
            lines += [
                "# --- \(i + 1)) \(copy.target.lastPathComponent)",
                "_pspe_src=\(src); _pspe_dst=\(dst); _pspe_tmp=\(tmp); _pspe_meta=\(meta)",
                "[ -f \"$_pspe_src\" ] || _pspe_fail \"staging 文件不存在：$_pspe_src\"",
                "[ -f \"$_pspe_dst\" ] || _pspe_fail \"目标文件不存在：$_pspe_dst\"",
                // 1) 记录原属主/权限
                "stat -f '%u %g %Lp' \"$_pspe_dst\" > \"$_pspe_meta\" || _pspe_fail \"无法读取目标属性：$_pspe_dst\"",
                // 2) 写同目录临时文件（此时目标完好）
                "cat \"$_pspe_src\" > \"$_pspe_tmp\" || { rm -f \"$_pspe_tmp\" \"$_pspe_meta\"; _pspe_fail \"写入临时文件失败：$_pspe_tmp\"; }",
                // 3) 校验字节数，杜绝半截文件 / 假成功
                "[ \"$(stat -f '%z' \"$_pspe_tmp\")\" = \"$(stat -f '%z' \"$_pspe_src\")\" ] || { rm -f \"$_pspe_tmp\" \"$_pspe_meta\"; _pspe_fail \"字节数校验失败：$_pspe_dst\"; }",
                // 4) 恢复属主/权限
                "chown \"$(cut -d' ' -f1 \"$_pspe_meta\"):$(cut -d' ' -f2 \"$_pspe_meta\")\" \"$_pspe_tmp\" || { rm -f \"$_pspe_tmp\" \"$_pspe_meta\"; _pspe_fail \"恢复属主失败：$_pspe_dst\"; }",
                "chmod \"$(cut -d' ' -f3 \"$_pspe_meta\")\" \"$_pspe_tmp\" || { rm -f \"$_pspe_tmp\" \"$_pspe_meta\"; _pspe_fail \"恢复权限失败：$_pspe_dst\"; }",
                // 5) 原子替换
                "mv -f \"$_pspe_tmp\" \"$_pspe_dst\" || { rm -f \"$_pspe_tmp\" \"$_pspe_meta\"; _pspe_fail \"替换失败：$_pspe_dst\"; }",
                "rm -f \"$_pspe_meta\"",
                "",
            ]
        }

        for cmd in afterAll {
            lines.append("\(cmd) || _pspe_fail \"后续步骤失败：\(cmd)\"")
        }

        try lines.joined(separator: "\n").write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: scriptURL.path)
    }
}
