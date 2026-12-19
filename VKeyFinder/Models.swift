import Foundation

// MARK: - Scan state

enum ScanOutcome: String, Sendable {
    case idle
    case scanning
    case connectionFailed
    case accessUnavailable
    case targetNotFound
    case foundNoHits
    case candidates
    case likelyMaterial
}

struct ScanStatus: Equatable, Sendable {
    let outcome: ScanOutcome
    let title: String
    let detail: String
    let advice: String
    let systemImage: String

    static let idle = ScanStatus(
        outcome: .idle,
        title: "等待扫描",
        detail: "点击「开始扫描」：hd_connect → Photos 路径授权 → 枚举 Application / AppGroup metadata → 读取候选文件。",
        advice: "扫描在后台队列执行，只读目标容器；结果只在本机展示。",
        systemImage: "antenna.radiowaves.left.and.right"
    )

    static let scanning = ScanStatus(
        outcome: .scanning,
        title: "正在扫描",
        detail: "后台遍历引力域容器并搜索数字钥匙字段；请保持应用在前台。",
        advice: "",
        systemImage: "arrow.triangle.2.circlepath"
    )
}

// MARK: - Data model

struct ContainerMatch: Hashable, Sendable {
    let path: String
    let identifier: String
    let isAppGroup: Bool
    let metadataPath: String
    let isExactTarget: Bool

    var sourceLabel: String { isAppGroup ? "AppGroup" : "Application" }
}

struct FinderResult: Identifiable, Hashable, Sendable {
    let id: UUID
    let path: String
    let size: UInt64
    let reasons: [String]
    let snippets: [String]
    let likelyKeyMaterial: Bool
    let containerIdentifier: String
    let isAppGroup: Bool
    let matchedKeywords: [String]

    init(
        id: UUID = UUID(),
        path: String,
        size: UInt64,
        reasons: [String],
        snippets: [String],
        likelyKeyMaterial: Bool,
        containerIdentifier: String,
        isAppGroup: Bool,
        matchedKeywords: [String]
    ) {
        self.id = id
        self.path = path
        self.size = size
        self.reasons = reasons
        self.snippets = snippets
        self.likelyKeyMaterial = likelyKeyMaterial
        self.containerIdentifier = containerIdentifier
        self.isAppGroup = isAppGroup
        self.matchedKeywords = matchedKeywords
    }
}

struct ScanLimits: Sendable {
    var maxDepth = 9
    var maxDirectories = 2500
    var maxFilesPerContainer = 6000
    var maxTextBytes = 2 * 1024 * 1024
    var maxSQLiteBytes = 8 * 1024 * 1024
    var maxTotalReadBytes: UInt64 = 192 * 1024 * 1024
    var readChunkBytes = 256 * 1024
    var maxResults = 250
    var maxSnippetsPerResult = 8
    var maxPlistValues = 5000

    static let `default` = ScanLimits()
}

struct ScanReport: Sendable {
    let status: ScanStatus
    let results: [FinderResult]
    let containers: [ContainerMatch]
    let scannedFiles: Int
    let scannedBytes: UInt64
    let visitedDirectories: Int
    let skippedFiles: Int
    let elapsed: TimeInterval
    let truncated: Bool
}

// MARK: - Export helpers

extension UInt64 {
    var byteText: String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: self), countStyle: .file)
    }
}

extension TimeInterval {
    var durationText: String {
        String(format: "%.1fs", self)
    }
}

extension FinderResult {
    var exportText: String {
        exportLines(index: nil).joined(separator: "\n")
    }

    func exportLines(index: Int?) -> [String] {
        var lines: [String] = []
        let prefix = index.map { "[\($0)] " } ?? ""
        lines.append("\(prefix)\(likelyKeyMaterial ? "疑似钥匙材料" : "候选命中")")
        lines.append("path: \(path)")
        lines.append("size: \(size) B (\(size.byteText))")
        lines.append("container: \(containerIdentifier) [\(isAppGroup ? "AppGroup" : "Application")]")
        lines.append("reasons: \(reasons.joined(separator: " | "))")
        if !matchedKeywords.isEmpty {
            lines.append("keywords: \(matchedKeywords.joined(separator: ", "))")
        }
        if snippets.isEmpty {
            lines.append("snippets: (无)")
        } else {
            lines.append("snippets:")
            for snippet in snippets {
                lines.append("  \(snippet)")
            }
        }
        return lines
    }
}

enum ExportFormatter {
    static func make(
        status: ScanStatus,
        results: [FinderResult],
        containers: [ContainerMatch],
        scannedFiles: Int,
        scannedBytes: UInt64,
        elapsed: TimeInterval,
        truncated: Bool
    ) -> String {
        var lines: [String] = []
        lines.append("VKeyFinder 扫描结果")
        lines.append("状态: \(status.title)")
        lines.append("说明: \(status.detail)")
        if !status.advice.isEmpty {
            lines.append("建议: \(status.advice)")
        }
        let truncation = truncated ? " | 部分读取或达到扫描上限" : ""
        lines.append("容器: \(containers.count) | 文件: \(scannedFiles) | 读取: \(scannedBytes.byteText) | 用时: \(elapsed.durationText)\(truncation)")
        lines.append("边界: hotd0g 覆盖 mobile 的 Containers / Media / Library；Keychain、TCC、live Health 不可读。")

        if !containers.isEmpty {
            lines.append("")
            lines.append("命中容器:")
            for container in containers {
                lines.append("- \(container.identifier) [\(container.sourceLabel)] \(container.path)")
            }
        }

        lines.append("")
        lines.append("结果: \(results.count)")
        for (offset, result) in results.enumerated() {
            lines.append("")
            lines.append(contentsOf: result.exportLines(index: offset + 1))
        }
        return lines.joined(separator: "\n")
    }
}
