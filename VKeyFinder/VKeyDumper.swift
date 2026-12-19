import Foundation
import CryptoKit

/// 读取引力域 / AppGroup 容器内的关键文件，生成可离线解析的 base64 JSON。
///
/// 输出不经过任何网络：写入 App 自己的 Documents/VKeyFinder-keyfiles.json，
/// 由 UI 的 ShareLink 交给用户。读取来源只有 hotd0g 的 hd_list / hd_read。
final class VKeyDumper: @unchecked Sendable {
    private typealias Dict = [AnyHashable: Any]

    private static let targetBundleID = "com.changan.uni"
    private static let applicationRoot = "/private/var/mobile/Containers/Data/Application"
    private static let appGroupRoot = "/private/var/mobile/Containers/Shared/AppGroup"
    private static let metadataName = ".com.apple.mobile_container_manager.metadata.plist"

    private let maxFileBytes: UInt64 = 16 * 1024 * 1024
    private let maxTotalBytes: UInt64 = 64 * 1024 * 1024
    private let maxFiles = 160
    private let chunkBytes: UInt64 = 256 * 1024
    private let log: (String) -> Void

    private static let skippedDirectoryNames: Set<String> = [
        "caches", "tmp", "logs", "log", "webkit", "httpstorages", "cookies",
        "snapshots", "splashboard", "frameworks", "plugins", "_codesignature",
        "com.apple.metadata", "com.apple.nsurlsessiond", "com.apple.WebKit"
    ]

    private static let skippedFileExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif",
        "ico", "svg", "mp4", "mov", "m4v", "avi", "mkv", "mp3", "m4a", "aac",
        "wav", "caf", "aiff", "ttf", "otf", "woff", "woff2", "pdf", "zip", "gz",
        "tar", "tgz", "7z", "rar", "nib", "car", "metallib", "dylib", "so",
        "a", "o", "swiftmodule", "swiftdoc", "bc", "map", "ds_store", "log",
        "mp4a", "vtt", "srt", "html", "htm", "css", "js"
    ]

    init(log: @escaping (String) -> Void) {
        self.log = log
    }

    // MARK: - Entry

    func export() -> URL? {
        log("dumper: hd_connect")
        let connect = Self.dict(hd_connect())
        guard connect.kdBool("ok") else {
            log("dumper: hd_connect ok=false，停止导出")
            return nil
        }

        let targets = discoverTargets()
        log("dumper: 命中容器 \(targets.count) 个")
        guard !targets.isEmpty else { return nil }

        var exported: [[String: Any]] = []
        var totalBytes = 0
        for target in targets {
            if exported.count >= maxFiles || totalBytes >= Int(maxTotalBytes) { break }
            let root = target["path"] as? String ?? ""
            let identifier = target["identifier"] as? String ?? ""
            let source = target["source"] as? String ?? ""
            let files = collectAndRead(container: root, identifier: identifier, source: source,
                                       budget: maxTotalBytes - UInt64(totalBytes),
                                       already: exported.count)
            exported.append(contentsOf: files)
            for f in files { totalBytes += (f["size"] as? Int ?? 0) }
            log("dumper: [\(source)] \(identifier) -> \(files.count) 个文件")
        }

        guard !exported.isEmpty else {
            log("dumper: 没有可导出的文件")
            return nil
        }

        let device = Self.makeDeviceInfo()
        let rootObj: [String: Any] = [
            "tool": "VKeyFinder keyfile dump",
            "version": "1.1.0",
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "note": "base64 is raw file content read read-only via hotd0g; parse NSKeyedArchiver plist and SQLite offline",
            "device": device,
            "containers": targets,
            "files": exported
        ]

        do {
            let data = try JSONSerialization.data(withJSONObject: rootObj,
                                                  options: [.prettyPrinted, .sortedKeys])
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url = dir.appendingPathComponent("VKeyFinder-keyfiles.json")
            try data.write(to: url, options: .atomic)
            log("dumper: 已写出 \(exported.count) 个文件 / \(totalBytes) B -> \(url.lastPathComponent)")
            return url
        } catch {
            log("dumper: 写入失败 \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Container discovery

    private func discoverTargets() -> [[String: Any]] {
        var out: [[String: Any]] = []
        var seen = Set<String>()
        let routes: [(String, String)] = [
            (Self.applicationRoot, "Application"),
            (Self.appGroupRoot, "AppGroup")
        ]

        for (root, label) in routes {
            _ = hd_photos_grant(root)
            let listing = Self.dict(hd_list(root))
            let entries = Self.entryList(listing)
            log("dumper: hd_list \(label) root entries=\(entries.count) ok=\(listing.kdBool("ok"))")

            for entry in entries {
                guard entry.kdBool("isDir"), !entry.kdBool("isLink") else { continue }
                let name = entry.kdString("name")
                guard UUID(uuidString: name) != nil else { continue }
                let containerPath = entry.kdString("path").isEmpty ? root + "/" + name : entry.kdString("path")

                var metadata = readMetadata(containerPath: containerPath, assumeGranted: label == "Application")
                if metadata == nil {
                    _ = hd_photos_grant(containerPath)
                    metadata = readMetadata(containerPath: containerPath, assumeGranted: true)
                }
                guard let meta = metadata else { continue }
                let identifier = Self.stringValue(meta["MCMMetadataIdentifier"])
                guard !identifier.isEmpty else { continue }
                let lower = identifier.lowercased()
                let matched: Bool
                if label == "Application" {
                    matched = lower == Self.targetBundleID || lower.hasPrefix("com.changan.")
                } else {
                    matched = lower.contains("changan") || lower.contains("uni.dtcard") || lower.contains("com.changan.uni")
                }
                guard matched, seen.insert(containerPath).inserted else { continue }
                out.append([
                    "identifier": identifier,
                    "source": label,
                    "path": containerPath
                ])
                log("dumper: 命中容器 [\(label)] \(identifier)")
            }
        }
        return out
    }

    private func readMetadata(containerPath: String, assumeGranted: Bool) -> [String: Any]? {
        let path = containerPath + "/" + Self.metadataName
        let result = Self.dict(hd_read(path, 0, 65536))
        guard let data = Self.dataValue(result["data"]), !data.isEmpty else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return nil
        }
        return plist as? [String: Any]
    }

    // MARK: - File collection

    private func collectAndRead(container: String, identifier: String, source: String,
                                budget: UInt64, already: Int) -> [[String: Any]] {
        struct Item {
            let path: String
            let relative: String
            let name: String
            let size: UInt64
            let score: Int
        }

        var queue: [(String, String, Int)] = [(container, "", 0)]
        var head = 0
        var candidates: [Item] = []
        let perContainerLimit = max(16, min(maxFiles - already, 160))

        while head < queue.count && candidates.count < perContainerLimit {
            let (current, relativeBase, depth) = queue[head]
            head += 1
            if depth > 6 { continue }
            let listing = Self.dict(hd_list(current))
            let entries = Self.entryList(listing)
            for entry in entries {
                let name = entry.kdString("name")
                if name.isEmpty || name == "." || name == ".." { continue }
                if entry.kdBool("isLink") { continue }
                let path = entry.kdString("path").isEmpty ? current + "/" + name : entry.kdString("path")
                let relative = relativeBase.isEmpty ? name : relativeBase + "/" + name
                let lowerRel = relative.lowercased()
                let lowerName = name.lowercased()

                if entry.kdBool("isDir") {
                    if Self.skippedDirectoryNames.contains(lowerName) { continue }
                    if lowerName.hasPrefix("com.apple.") { continue }
                    let components = lowerRel.split(separator: "/").map(String.init)
                    if components.contains("log") || components.contains("logs") || components.contains("caches") { continue }
                    queue.append((path, relative, depth + 1))
                    continue
                }

                let ext = (name as NSString).pathExtension.lowercased()
                if Self.skippedFileExtensions.contains(ext) { continue }
                let size = entry.kdUInt64("size")
                guard size > 0, size <= maxFileBytes else { continue }

                let roots = ["library/preferences/", "library/application support/", "documents/", "library/", "store/", "shared/"]
                let inInterestingTree = roots.contains { lowerRel.hasPrefix($0) || lowerRel.contains("/" + $0) }
                let nameHits = ["vkey", "cywall", "gd_", "gdv", "store.db", "secure", "key", "token", "ble", "dtcard", "cert", "pin", "share", "unikey"]
                let isNamed = nameHits.contains { lowerName.contains($0) } || lowerRel.contains("vkey") || lowerRel.contains("cywall")
                guard inInterestingTree || isNamed else { continue }

                var score = 0
                if lowerName == "com.changan.uni.plist" || lowerRel.contains("com.changan.uni.plist") { score += 1000 }
                if lowerName == "gd_vkey_common_user_defaults.plist" || lowerName.contains("gd_vkey") { score += 950 }
                if lowerName == "store.db" || lowerName.hasPrefix("store.db") { score += 900 }
                if lowerName.contains("vkey") || lowerName.contains("cywall") || lowerName.contains("dtcard") { score += 500 }
                if ext == "db" || ext == "sqlite" || ext == "sqlite3" || ext == "plist" { score += 300 }
                if lowerRel.contains("library/preferences/") { score += 200 }
                if lowerRel.contains("library/application support/") { score += 160 }
                if lowerRel.contains("documents/") { score += 120 }
                if lowerRel.contains("appgroup") || source == "AppGroup" { score += 80 }
                if ext.isEmpty { score += 15 }
                if size <= 256 * 1024 { score += 10 } else if size > 8 * 1024 * 1024 { score -= 50 }
                candidates.append(Item(path: path, relative: relative, name: name, size: size, score: score))
            }
        }

        candidates.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.size != b.size { return a.size < b.size }
            return a.path < b.path
        }

        var out: [[String: Any]] = []
        var used: UInt64 = 0
        for c in candidates {
            if out.count >= perContainerLimit || used >= budget { break }
            if let data = readFull(path: c.path, size: c.size, maxBytes: min(maxFileBytes, budget - used)) {
                let file: [String: Any] = [
                    "path": c.path,
                    "relativePath": c.relative,
                    "name": c.name,
                    "size": data.count,
                    "sha256": Self.hex(Data(SHA256.hash(data: data))),
                    "container": identifier,
                    "source": source,
                    "base64": data.base64EncodedString()
                ]
                out.append(file)
                used += UInt64(data.count)
            }
        }
        return out
    }

    private func readFull(path: String, size: UInt64, maxBytes: UInt64) -> Data? {
        let target = min(size, maxBytes)
        guard target > 0 else { return nil }
        var data = Data()
        var offset: UInt64 = 0
        while UInt64(data.count) < target {
            let want = min(chunkBytes, target - UInt64(data.count))
            let result = Self.dict(hd_read(path, offset, want))
            guard result.kdBool("ok"), let chunk = Self.dataValue(result["data"]), !chunk.isEmpty else { break }
            data.append(chunk)
            offset += UInt64(chunk.count)
            if UInt64(chunk.count) < want { break }
        }
        return data.isEmpty ? nil : data
    }

    // MARK: - Bridging helpers

    private static func makeDeviceInfo() -> [String: String] {
        var out: [String: String] = [:]
        let identity = dict(hd_identity())
        for key in identity.keys {
            let name = String(describing: key)
            let value = String(describing: identity[key] ?? "")
            out[name] = value
        }
        out["bundleID"] = Bundle.main.bundleIdentifier ?? ""
        return out
    }

    private static func dict(_ value: Any?) -> Dict {
        if let d = value as? Dict { return d }
        if let d = value as? [String: Any] {
            var out: Dict = [:]
            for (k, v) in d { out[AnyHashable(k)] = v }
            return out
        }
        if let d = value as? NSDictionary {
            var out: Dict = [:]
            for key in d.allKeys { out[AnyHashable(String(describing: key))] = d.object(forKey: key) }
            return out
        }
        return [:]
    }

    private static func entryList(_ dictionary: Dict) -> [Dict] {
        guard let raw = dictionary["entries"] as? [Any] else { return [] }
        return raw.map { dict($0) }
    }

    private static func dataValue(_ value: Any?) -> Data? {
        if let data = value as? Data { return data }
        if let data = value as? NSData { return Data(referencing: data) }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Dictionary convenience for the dumper

private extension Dictionary where Key == AnyHashable {
    func kdBool(_ key: String) -> Bool {
        if let number = self[key] as? NSNumber { return number.boolValue }
        if let value = self[key] as? Bool { return value }
        return false
    }

    func kdString(_ key: String) -> String {
        self[key] as? String ?? ""
    }

    func kdUInt64(_ key: String) -> UInt64 {
        if let number = self[key] as? NSNumber { return number.uint64Value }
        if let string = self[key] as? String { return UInt64(string) ?? 0 }
        return 0
    }
}
