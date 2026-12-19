import Foundation
import SwiftUI

@MainActor
struct ContentView: View {
    @StateObject private var viewModel = FinderViewModel()
    @State private var toast: String?

    var body: some View {
        ZStack {
            TechBackground()

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        HeaderView()
                        ScanButton(isScanning: viewModel.isScanning) {
                            viewModel.scan()
                        }
                        StatusCard(
                            status: viewModel.status,
                            containers: viewModel.containers.count,
                            scannedFiles: viewModel.scannedFiles,
                            scannedBytes: viewModel.scannedBytes,
                            elapsed: viewModel.elapsed,
                            truncated: viewModel.truncated
                        )
                        BoundaryBanner()
                        KeyFilesExportCard(
                            isDumping: viewModel.isDumping,
                            dumpURL: viewModel.dumpURL,
                            summary: viewModel.dumpSummary,
                            onExport: { viewModel.exportKeyFiles() }
                        )
                        ResultsHeader(
                            resultCount: viewModel.results.count,
                            likelyCount: viewModel.likelyCount,
                            exportText: viewModel.exportText,
                            hasResults: !viewModel.results.isEmpty,
                            onCopyAll: { copyAll() }
                        )
                        ResultsContent(
                            results: viewModel.results,
                            status: viewModel.status,
                            onCopyPath: { copyPath($0) },
                            onCopyResult: { copyResult($0) }
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 22)
                }

                LogPanel(
                    logText: viewModel.logText,
                    lineCount: viewModel.logs.count,
                    onClear: { viewModel.clearLogs() }
                )
            }

            if let toast = toast {
                ToastView(message: toast)
                    .padding(.top, 8)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .preferredColorScheme(.dark)
        .tint(Palette.accent)
    }

    private func copyAll() {
        viewModel.copyAll()
        showToast("已复制全部结果")
    }

    private func copyPath(_ result: FinderResult) {
        viewModel.copyPath(result)
        showToast("已复制路径")
    }

    private func copyResult(_ result: FinderResult) {
        viewModel.copy(result)
        showToast("已复制此条")
    }

    private func showToast(_ message: String) {
        withAnimation(.easeOut(duration: 0.18)) { toast = message }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if toast == message {
                withAnimation(.easeIn(duration: 0.18)) { toast = nil }
            }
        }
    }
}

// MARK: - Palette

private enum Palette {
    static let backgroundTop = Color(red: 0.025, green: 0.045, blue: 0.075)
    static let backgroundBottom = Color(red: 0.012, green: 0.022, blue: 0.040)
    static let panel = Color(red: 0.055, green: 0.082, blue: 0.120)
    static let panelRaised = Color(red: 0.075, green: 0.105, blue: 0.150)
    static let code = Color(red: 0.030, green: 0.050, blue: 0.080)
    static let stroke = Color.white.opacity(0.09)
    static let accent = Color(red: 0.22, green: 0.90, blue: 0.82)
    static let accentBlue = Color(red: 0.40, green: 0.68, blue: 1.0)
    static let text = Color.white.opacity(0.95)
    static let muted = Color.white.opacity(0.58)
    static let faint = Color.white.opacity(0.35)
    static let warning = Color(red: 1.0, green: 0.75, blue: 0.32)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.48)
    static let success = Color(red: 0.48, green: 0.92, blue: 0.62)
}

private extension ScanOutcome {
    var tint: Color {
        switch self {
        case .idle:
            return Palette.accentBlue
        case .scanning:
            return Palette.accent
        case .connectionFailed, .accessUnavailable:
            return Palette.danger
        case .targetNotFound, .foundNoHits:
            return Palette.warning
        case .candidates:
            return Palette.accentBlue
        case .likelyMaterial:
            return Palette.success
        }
    }
}

// MARK: - Background and header

private struct TechBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Palette.backgroundTop, Palette.backgroundBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            GeometryReader { geo in
                Path { path in
                    let step: CGFloat = 30
                    var x: CGFloat = 0
                    while x <= geo.size.width {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: geo.size.height))
                        x += step
                    }
                    var y: CGFloat = 0
                    while y <= geo.size.height {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geo.size.width, y: y))
                        y += step
                    }
                }
                .stroke(Color.white.opacity(0.028), lineWidth: 0.5)
            }

            RadialGradient(
                colors: [Palette.accent.opacity(0.13), Color.clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 420
            )
            RadialGradient(
                colors: [Palette.accentBlue.opacity(0.10), Color.clear],
                center: .bottomLeading,
                startRadius: 10,
                endRadius: 380
            )
        }
        .ignoresSafeArea()
    }
}

private struct HeaderView: View {
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Palette.accent.opacity(0.22), Palette.accentBlue.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Palette.accent.opacity(0.35), lineWidth: 1)
                Image(systemName: "key.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text("VKEY FINDER")
                    .font(.system(size: 24, weight: .heavy, design: .rounded))
                    .foregroundColor(Palette.text)
                    .kerning(1.2)
                Text("引力域 · 数字钥匙材料扫描")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Palette.muted)
            }

            Spacer(minLength: 8)

            Text("iOS 16+")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(Palette.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(Palette.accent.opacity(0.10)))
                .overlay(Capsule().stroke(Palette.accent.opacity(0.25), lineWidth: 0.8))
        }
    }
}

// MARK: - Scan button

private struct ScanButton: View {
    let isScanning: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if isScanning {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.backgroundBottom))
                        .scaleEffect(0.9)
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .bold))
                }
                Text(isScanning ? "扫描中…" : "开始扫描")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Text(isScanning ? "READING" : "READ-ONLY")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .opacity(0.65)
            }
            .foregroundColor(Palette.backgroundBottom)
            .padding(.horizontal, 16)
            .frame(height: 52)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(
                    colors: isScanning
                        ? [Palette.accent.opacity(0.7), Palette.accentBlue.opacity(0.7)]
                        : [Palette.accent, Palette.accentBlue],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
            )
            .shadow(color: Palette.accent.opacity(isScanning ? 0.08 : 0.24), radius: 16, x: 0, y: 8)
        }
        .buttonStyle(.plain)
        .disabled(isScanning)
        .opacity(isScanning ? 0.85 : 1.0)
    }
}

// MARK: - Status

private struct StatusCard: View {
    let status: ScanStatus
    let containers: Int
    let scannedFiles: Int
    let scannedBytes: UInt64
    let elapsed: TimeInterval
    let truncated: Bool

    private var tone: Color { status.outcome.tint }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tone.opacity(0.12))
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(tone.opacity(0.28), lineWidth: 1)
                    Image(systemName: status.systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tone)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 5) {
                    Text(status.title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(Palette.text)
                    Text(status.detail)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(2)
                }
            }

            if !status.advice.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(tone)
                        .padding(.top, 2)
                    Text(status.advice)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Palette.text.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(2)
                }
                .padding(10)
                .background(tone.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 8) {
                MetricChip(label: "容器", value: "\(containers)")
                MetricChip(label: "文件", value: "\(scannedFiles)")
                MetricChip(label: "读取", value: scannedBytes.byteText)
                MetricChip(label: "用时", value: elapsed.durationText)
                if truncated {
                    MetricChip(label: "状态", value: "部分读取", tint: Palette.warning)
                }
            }
        }
        .padding(16)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Palette.stroke, lineWidth: 1)
        )
    }
}

private struct MetricChip: View {
    let label: String
    let value: String
    var tint: Color = Palette.text

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(Palette.faint)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panelRaised.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Palette.stroke, lineWidth: 0.6)
        )
    }
}

private struct BoundaryBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Palette.accentBlue)
            VStack(alignment: .leading, spacing: 3) {
                Text("权限边界")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.text)
                Text("v1.2.1：实测 /private/var/Keychains 与 /private/var/mobile/Library/Keychains；Photos 路径被前缀检查拒绝时，继续尝试通用 bookmark、LocalStorage fid=inode 与 App Documents 符号链接三种路线。")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.accentBlue.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Palette.accentBlue.opacity(0.16), lineWidth: 0.8)
        )
    }
}

// MARK: - Key file export

private struct KeyFilesExportCard: View {
    let isDumping: Bool
    let dumpURL: URL?
    let summary: String
    let onExport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("关键文件离线导出")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(Palette.text)
                    Text("只读打包 Preferences / Application Support / store.db / AppGroup；探测 Keychain DB/WAL 及多种授权绕过路线")
                        .font(.system(size: 10.5))
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 8) {
                Button(action: onExport) {
                    HStack(spacing: 5) {
                        if isDumping {
                            ProgressView().controlSize(.small).tint(Palette.accent)
                        } else {
                            Image(systemName: "archivebox.fill")
                        }
                        Text(isDumping ? "读取中…" : "导出关键文件")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(Palette.backgroundBottom)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isDumping)

                if let url = dumpURL {
                    ShareLink(item: url) {
                        Label("分享 keyfiles.json", systemImage: "square.and.arrow.up")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.accent)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(Palette.accent.opacity(0.10), in: Capsule())
                            .overlay(Capsule().stroke(Palette.accent.opacity(0.25), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 11.5))
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel.opacity(0.78), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.accent.opacity(0.20), lineWidth: 0.8))
    }
}

// MARK: - Results

private struct ResultsHeader: View {
    let resultCount: Int
    let likelyCount: Int
    let exportText: String
    let hasResults: Bool
    let onCopyAll: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("扫描结果")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.text)
                Text(resultCount == 0 ? "暂无命中" : "\(resultCount) 条 · 疑似 \(likelyCount) 条")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(Palette.muted)
            }

            Spacer(minLength: 4)

            Button(action: onCopyAll) {
                Label("全部复制", systemImage: "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Palette.text.opacity(0.86))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Palette.panelRaised, in: Capsule())
                    .overlay(Capsule().stroke(Palette.stroke, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(!hasResults)
            .opacity(hasResults ? 1 : 0.45)

            ShareLink(item: exportText) {
                Label("分享", systemImage: "square.and.arrow.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Palette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Palette.accent.opacity(0.09), in: Capsule())
                    .overlay(Capsule().stroke(Palette.accent.opacity(0.22), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(!hasResults)
            .opacity(hasResults ? 1 : 0.45)
        }
    }
}

private struct ResultsContent: View {
    let results: [FinderResult]
    let status: ScanStatus
    let onCopyPath: (FinderResult) -> Void
    let onCopyResult: (FinderResult) -> Void

    var body: some View {
        if results.isEmpty {
            EmptyResultsCard(status: status)
        } else {
            VStack(spacing: 10) {
                ForEach(results.indices, id: \.self) { index in
                    let result = results[index]
                    ResultCard(
                        index: index + 1,
                        result: result,
                        onCopyPath: { onCopyPath(result) },
                        onCopyResult: { onCopyResult(result) }
                    )
                }
            }
        }
    }
}

private struct EmptyResultsCard: View {
    let status: ScanStatus

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: status.outcome == .scanning ? "hourglass" : "doc.text.magnifyingglass")
                .font(.system(size: 26, weight: .regular))
                .foregroundColor(status.outcome.tint.opacity(0.85))
            Text(status.outcome == .idle ? "尚未扫描" : (status.outcome == .scanning ? "正在遍历容器…" : "没有可列出的命中条目"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Palette.text.opacity(0.82))
            Text(status.outcome == .idle ? "结果会按「疑似钥匙材料 / 候选命中」列出，可展开查看上下文片段。" : "查看上方状态卡与底部日志，确认连接、容器发现、命中与截断情况。")
                .font(.system(size: 11.5))
                .foregroundColor(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 18)
        .background(Palette.panel.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Palette.stroke, lineWidth: 1)
        )
    }
}

private struct TagPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundColor(color)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.10), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.22), lineWidth: 0.6))
    }
}

private struct ResultCard: View {
    let index: Int
    let result: FinderResult
    let onCopyPath: () -> Void
    let onCopyResult: () -> Void

    @State private var expanded = false

    private var badgeColor: Color {
        result.likelyKeyMaterial ? Palette.success : Palette.accentBlue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Text(String(format: "%02d", index))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(badgeColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(badgeColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    VStack(alignment: .leading, spacing: 7) {
                        Text(result.path)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundColor(Palette.text.opacity(0.92))
                            .multilineTextAlignment(.leading)
                            .lineLimit(expanded ? nil : 2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)

                        HStack(spacing: 6) {
                            TagPill(text: result.likelyKeyMaterial ? "疑似钥匙材料" : "候选命中", color: badgeColor)
                            TagPill(text: result.size.byteText, color: Palette.muted)
                            if result.isAppGroup {
                                TagPill(text: "AppGroup", color: Palette.warning)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Palette.faint)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .padding(.top, 4)
                }
                .padding(13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Rectangle()
                    .fill(Palette.stroke)
                    .frame(height: 1)
                VStack(alignment: .leading, spacing: 12) {
                    if !result.reasons.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("命中原因")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(Palette.faint)
                            ForEach(Array(result.reasons.enumerated()), id: \.offset) { item in
                                HStack(alignment: .top, spacing: 6) {
                                    Circle()
                                        .fill(Palette.accent.opacity(0.7))
                                        .frame(width: 4, height: 4)
                                        .padding(.top, 5)
                                    Text(item.element)
                                        .font(.system(size: 11.5))
                                        .foregroundColor(Palette.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    if !result.snippets.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("上下文片段")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(Palette.faint)
                            ForEach(Array(result.snippets.enumerated()), id: \.offset) { item in
                                Text(item.element)
                                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                                    .foregroundColor(Palette.text.opacity(0.82))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(9)
                                    .background(Palette.code, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(Palette.stroke, lineWidth: 0.6)
                                    )
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button(action: onCopyPath) {
                            Label("复制路径", systemImage: "link")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Palette.text.opacity(0.85))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Palette.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(Palette.stroke, lineWidth: 0.8)
                                )
                        }
                        .buttonStyle(.plain)

                        Button(action: onCopyResult) {
                            Label("复制此条", systemImage: "doc.on.doc")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Palette.backgroundBottom)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    LinearGradient(
                                        colors: [Palette.accent, Palette.accentBlue],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.top, 12)
                .padding(.bottom, 13)
            }
        }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(result.likelyKeyMaterial ? Palette.success.opacity(0.28) : Palette.stroke, lineWidth: 1)
        )
    }
}

// MARK: - Log and toast

private struct LogPanel: View {
    let logText: String
    let lineCount: Int
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Palette.accent)
                    .frame(width: 6, height: 6)
                    .shadow(color: Palette.accent.opacity(0.6), radius: 4)
                Text("扫描日志")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.text.opacity(0.85))
                Text("\(lineCount) 行")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(Palette.faint)
                Spacer()
                Button("清空", action: onClear)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Palette.muted)
                    .buttonStyle(.plain)
                    .disabled(logText.isEmpty)
                    .opacity(logText.isEmpty ? 0.35 : 1.0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 9)
            .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(logText.isEmpty ? "等待扫描…" : logText)
                            .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                            .foregroundColor(logText.isEmpty ? Palette.faint : Color.white.opacity(0.70))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 10)
                        Color.clear.frame(height: 1).id("log-bottom")
                    }
                }
                .frame(height: 168)
                .onChange(of: logText) { _ in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo("log-bottom", anchor: .bottom)
                    }
                }
            }
        }
        .background(Palette.code.opacity(0.97))
        .overlay(Rectangle().fill(Palette.stroke).frame(height: 1), alignment: .top)
    }
}

private struct ToastView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(Palette.backgroundBottom)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Palette.accent))
            .shadow(color: Palette.accent.opacity(0.25), radius: 12, y: 4)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}
