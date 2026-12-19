import Combine
import Foundation
import UIKit

@MainActor
final class FinderViewModel: ObservableObject {
    @Published private(set) var status: ScanStatus = .idle
    @Published private(set) var results: [FinderResult] = []
    @Published private(set) var containers: [ContainerMatch] = []
    @Published private(set) var logs: [String] = []
    @Published private(set) var isScanning = false
    @Published private(set) var scannedFiles = 0
    @Published private(set) var scannedBytes: UInt64 = 0
    @Published private(set) var visitedDirectories = 0
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var truncated = false

    private let logLimit = 1200
    private var scanSerial = 0

    init() {
        hd_set_logger { [weak self] line in
            let text = line ?? ""
            Task { @MainActor [weak self] in
                self?.appendLog("[hotd0g] \(text)")
            }
        }
    }

    var logText: String {
        logs.joined(separator: "\n")
    }

    var likelyCount: Int {
        results.filter(\.likelyKeyMaterial).count
    }

    var exportText: String {
        ExportFormatter.make(
            status: status,
            results: results,
            containers: containers,
            scannedFiles: scannedFiles,
            scannedBytes: scannedBytes,
            elapsed: elapsed,
            truncated: truncated
        )
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        scanSerial += 1
        let serial = scanSerial

        status = .scanning
        results = []
        containers = []
        scannedFiles = 0
        scannedBytes = 0
        visitedDirectories = 0
        elapsed = 0
        truncated = false
        appendLog("[ui] 开始扫描（只读；后台队列）")

        let scanner = VKeyScanner(limits: .default) { [weak self] line in
            Task { @MainActor [weak self] in
                self?.appendLog("[scan] \(line)")
            }
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let report = scanner.run()
            Task { @MainActor [weak self] in
                self?.finish(report, serial: serial)
            }
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    func copyAll() {
        UIPasteboard.general.string = exportText
    }

    func copy(_ result: FinderResult) {
        UIPasteboard.general.string = result.exportText
    }

    func copyPath(_ result: FinderResult) {
        UIPasteboard.general.string = result.path
    }

    private func finish(_ report: ScanReport, serial: Int) {
        guard serial == scanSerial else { return }
        results = report.results
        containers = report.containers
        scannedFiles = report.scannedFiles
        scannedBytes = report.scannedBytes
        visitedDirectories = report.visitedDirectories
        elapsed = report.elapsed
        truncated = report.truncated
        status = report.status
        isScanning = false
        appendLog("[ui] 扫描结束：\(report.status.title)")
    }

    private func appendLog(_ line: String) {
        let text = line
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: " ")
        logs.append(text)
        if logs.count > logLimit {
            logs.removeFirst(logs.count - logLimit)
        }
    }
}
