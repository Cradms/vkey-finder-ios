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

    /// 最近一次系统 Keychain 探针摘要，供 UI 展示。
    private(set) var keychainSummary = ""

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

        var exported: [[String: Any]] = []
        var totalBytes = 0
        // 先探系统 Keychain，避免容器文件耗尽预算后漏掉 keychain-2.db / WAL。
        let keychain = probeSystemKeychain(budget: maxTotalBytes)
        exported.append(contentsOf: keychain.files)
        for f in keychain.files { totalBytes += (f["size"] as? Int ?? 0) }
        let dirOK = keychain.checks.filter { ($0["type"] as? String) == "directory" && ($0["listOK"] as? Bool) == true }.count
        keychainSummary = "Keychain 探针：读取 \(keychain.files.count) 个文件（目录枚举成功 \(dirOK)/\(Self.keychainDirectories.count)）"
        log("dumper: \(keychainSummary)")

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

        guard !exported.isEmpty || !keychain.checks.isEmpty else {
            log("dumper: 没有可导出的文件，Keychain 探针也没有返回结果")
            return nil
        }

        let device = Self.makeDeviceInfo()
        let rootObj: [String: Any] = [
            "tool": "VKeyFinder keyfile dump",
            "version": "1.2.1",
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "note": "base64 is raw file content read read-only via hotd0g; parse NSKeyedArchiver plist and SQLite offline. systemKeychainProbe records hotd0g directory/file grants; a successful raw keychain-2.db read still contains class-key wrapped data.",
            "device": device,
            "containers": targets,
            "systemKeychainProbe": keychain.checks,
            "keychainSummary": keychainSummary,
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

    // MARK: - System Keychain probe

    private static let keychainDirectories: [String] = [
        "/private/var/Keychains",
        "/private/var/mobile/Library/Keychains"
    ]

    private static let keychainDirectFiles: [String] = [
        "/private/var/Keychains/keychain-2.db",
        "/private/var/Keychains/keychain-2.db-wal",
        "/private/var/Keychains/keychain-2.db-shm",
        "/private/var/Keychains/keychain-2-debug.db",
        "/private/var/mobile/Library/Keychains/keychain-2.db",
        "/private/var/mobile/Library/Keychains/keychain-2.db-wal",
        "/private/var/mobile/Library/Keychains/keychain-2.db-shm"
    ]

    /// 通过 hotd0g 尝试读取系统 Keychain 目录。这里只做文件级探测与只读导出：
    /// 原始 SQLite 中的 data 列仍由 class key/securityd 保护，明文提取需要在官方进程内 Hook SecItem*。
    private func probeSystemKeychain(budget: UInt64) -> (files: [[String: Any]], checks: [[String: Any]]) {
        var files: [[String: Any]] = []
        var checks: [[String: Any]] = []
        var used: UInt64 = 0
        var seenPaths = Set<String>()

        func addFile(path: String, sizeHint: UInt64 = 0, source: String) {
            guard used < budget, !seenPaths.contains(path) else { return }
            let cap = min(maxFileBytes, budget - used)
            guard let data = readUpTo(path: path, maxBytes: cap), !data.isEmpty else {
                log("dumper: [Keychain] 读取失败 \(path)")
                return
            }
            seenPaths.insert(path)
            let record: [String: Any] = [
                "path": path,
                "relativePath": (path as NSString).lastPathComponent,
                "name": (path as NSString).lastPathComponent,
                "size": data.count,
                "sha256": Self.hex(Data(SHA256.hash(data: data))),
                "container": "SystemKeychain",
                "source": source,
                "base64": data.base64EncodedString()
            ]
            files.append(record)
            used += UInt64(data.count)
            log("dumper: [Keychain] 已读取 \(path) \(data.count) B (hint=\(sizeHint))")
        }

        for dir in Self.keychainDirectories {
            let grant = Self.dict(hd_photos_grant(dir))
            var listing = Self.dict(hd_list(dir))
            if !grant.kdBool("ok") {
                // 试另外两条 hotd0g 授权路线：通用路径 bookmark 与 LocalStorage fid=inode。
                let generic = Self.dict(hd_grant(dir))
                let fid = Self.dict(hd_fid_grant(dir))
                checks.append([
                    "type": "alternate-grant",
                    "path": dir,
                    "genericOK": generic.kdBool("ok"),
                    "genericStage": generic.kdString("stage"),
                    "genericError": generic.kdString("error"),
                    "genericResolvedPath": generic.kdString("resolvedPath"),
                    "fidOK": fid.kdBool("ok"),
                    "fidStage": fid.kdString("stage"),
                    "fidError": fid.kdString("detail"),
                    "fidResolvedPath": fid.kdString("resolved")
                ])
                log("dumper: [Keychain] alternate \(dir) generic=\(generic.kdBool("ok"))/\(generic.kdString("stage")) fid=\(fid.kdBool("ok"))/\(fid.kdString("stage"))")
                if generic.kdBool("ok") || fid.kdBool("ok") {
                    listing = Self.dict(hd_list(dir))
                }
            }
            let entries = Self.entryList(listing)
            let entryRecords: [[String: Any]] = entries.prefix(120).map { e in
                [
                    "name": e.kdString("name"),
                    "path": e.kdString("path"),
                    "isDir": e.kdBool("isDir"),
                    "isLink": e.kdBool("isLink"),
                    "size": e.kdUInt64("size")
                ]
            }
            let check: [String: Any] = [
                "type": "directory",
                "path": dir,
                "grantOK": grant.kdBool("ok"),
                "grantState": grant.kdString("state"),
                "grantError": grant.kdString("error"),
                "listOK": listing.kdBool("ok"),
                "listErrno": listing.hdInt("errnoValue"),
                "entryCount": entries.count,
                "entries": entryRecords
            ]
            checks.append(check)
            log("dumper: [Keychain] dir=\(dir) grant=\(grant.kdBool("ok")) state=\(grant.kdString("state")) list=\(listing.kdBool("ok")) errno=\(listing.hdInt("errnoValue")) entries=\(entries.count)")

            for e in entries {
                let name = e.kdString("name")
                if name.isEmpty || name == "." || name == ".." || e.kdBool("isDir") || e.kdBool("isLink") { continue }
                let lower = name.lowercased()
                let keep = lower.contains("keychain") || lower.hasSuffix(".db") || lower.hasSuffix(".db-wal") ||
                    lower.hasSuffix(".db-shm") || lower.hasSuffix(".plist") || lower.hasSuffix(".kb") ||
                    lower.contains("keybag") || lower.contains("backup")
                guard keep else { continue }
                let path = e.kdString("path").isEmpty ? dir + "/" + name : e.kdString("path")
                addFile(path: path, sizeHint: e.kdUInt64("size"), source: "SystemKeychainListing")
            }
        }

        for path in Self.keychainDirectFiles {
            if seenPaths.contains(path) { continue }
            let grant = Self.dict(hd_photos_grant(path))
            let status = Self.dict(hd_status(path))
            var generic: Dict = [:]
            var fid: Dict = [:]
            if !grant.kdBool("ok") {
                generic = Self.dict(hd_grant(path))
                if path.hasSuffix("/keychain-2.db") {
                    fid = Self.dict(hd_fid_grant(path))
                }
            }
            let before = files.count
            guard used < budget else { break }
            if grant.kdBool("ok") || generic.kdBool("ok") || fid.kdBool("ok") {
                addFile(path: path, sizeHint: status.kdUInt64("size"), source: "SystemKeychainDirect")
            }
            var record: [String: Any] = [
                "type": "file",
                "path": path,
                "grantOK": grant.kdBool("ok"),
                "grantState": grant.kdString("state"),
                "grantError": grant.kdString("error"),
                "statusOK": status.kdBool("ok"),
                "statusErrno": status.hdInt("errnoValue"),
                "size": status.kdUInt64("size"),
                "readOK": files.count > before
            ]
            if !generic.isEmpty {
                record["genericOK"] = generic.kdBool("ok")
                record["genericStage"] = generic.kdString("stage")
                record["genericError"] = generic.kdString("error")
            }
            if !fid.isEmpty {
                record["fidOK"] = fid.kdBool("ok")
                record["fidStage"] = fid.kdString("stage")
                record["fidError"] = fid.kdString("detail")
            }
            checks.append(record)
            log("dumper: [Keychain] file=\(path) grant=\(grant.kdBool("ok")) status=\(status.kdBool("ok")) generic=\(generic.kdBool("ok")) fid=\(fid.kdBool("ok")) read=\(files.count > before)")
        }

        // 额外测试路径检查绕过：在允许根（本 App Documents）下建立指向系统 Keychain 的符号链接。
        let symlink = probeKeychainSymlinks()
        files.append(contentsOf: symlink.files)
        checks.append(contentsOf: symlink.checks)
        return (files, checks)
    }

    /// 在 App 自己的 Documents（位于 /private/var/mobile/Containers 下）创建符号链接，
    /// 再把符号链接路径交给 hotd0g，观察 PhotosFileProvider 与 bookmark 能否跟随到系统 Keychain。
    private func probeKeychainSymlinks() -> (files: [[String: Any]], checks: [[String: Any]]) {
        var files: [[String: Any]] = []
        var checks: [[String: Any]] = []
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let links: [(String, String, Bool)] = [
            ("VKeyFinder-kc-dir-link", "/private/var/Keychains", true),
            ("VKeyFinder-kc-mobile-link", "/private/var/mobile/Library/Keychains", true),
            ("VKeyFinder-kc-db-link", "/private/var/Keychains/keychain-2.db", false)
        ]

        func capture(path: String, source: String, target: String, name: String) {
            guard let data = readUpTo(path: path, maxBytes: maxFileBytes), !data.isEmpty else { return }
            files.append([
                "path": path,
                "target": target,
                "relativePath": name,
                "name": name,
                "size": data.count,
                "sha256": Self.hex(Data(SHA256.hash(data: data))),
                "container": "SystemKeychain",
                "source": source,
                "base64": data.base64EncodedString()
            ])
            log("dumper: [KeychainSymlink] 已读取 \(path) -> \(target) \(data.count) B")
        }

        for (name, target, isDir) in links {
            let linkPath = docs.appendingPathComponent(name).path
            try? FileManager.default.removeItem(atPath: linkPath)
            do {
                try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: target)
            } catch {
                checks.append([
                    "type": "symlink",
                    "path": target,
                    "linkPath": linkPath,
                    "created": false,
                    "createError": error.localizedDescription
                ])
                continue
            }

            let photo = Self.dict(hd_photos_grant(linkPath))
            let generic = Self.dict(hd_grant(linkPath))
            let fid = Self.dict(hd_fid_grant(linkPath))
            let listing = Self.dict(hd_list(linkPath))
            let entries = Self.entryList(listing)
            var record: [String: Any] = [
                "type": "symlink",
                "path": target,
                "linkPath": linkPath,
                "created": true,
                "photoGrantOK": photo.kdBool("ok"),
                "photoGrantState": photo.kdString("state"),
                "photoGrantError": photo.kdString("error"),
                "genericOK": generic.kdBool("ok"),
                "genericStage": generic.kdString("stage"),
                "genericError": generic.kdString("error"),
                "fidOK": fid.kdBool("ok"),
                "fidStage": fid.kdString("stage"),
                "fidError": fid.kdString("detail"),
                "listOK": listing.kdBool("ok"),
                "listErrno": listing.hdInt("errnoValue"),
                "entryCount": entries.count
            ]
            log("dumper: [KeychainSymlink] \(target) photo=\(photo.kdBool("ok"))/\(photo.kdString("error")) generic=\(generic.kdBool("ok"))/\(generic.kdString("stage")) fid=\(fid.kdBool("ok"))/\(fid.kdString("stage")) list=\(listing.kdBool("ok")) entries=\(entries.count)")

            if isDir {
                let names = entries.map { $0.kdString("name") }.filter {
                    let l = $0.lowercased()
                    return l.contains("keychain") || l.hasSuffix(".db") || l.hasSuffix(".db-wal") || l.hasSuffix(".db-shm")
                }
                record["entries"] = entries.prefix(60).map { ["name": $0.kdString("name"), "isDir": $0.kdBool("isDir"), "size": $0.kdUInt64("size")] }
                for n in names {
                    capture(path: linkPath + "/" + n, source: "SystemKeychainSymlinkDir", target: target + "/" + n, name: n)
                }
            } else {
                capture(path: linkPath, source: "SystemKeychainSymlinkFile", target: target, name: name)
            }
            checks.append(record)
            try? FileManager.default.removeItem(atPath: linkPath)
        }
        return (files, checks)
    }

    /// 按实际可读长度分块读取，不依赖目录项里的 size 是否准确。
    private func readUpTo(path: String, maxBytes: UInt64) -> Data? {
        guard maxBytes > 0 else { return nil }
        var data = Data()
        var offset: UInt64 = 0
        while UInt64(data.count) < maxBytes {
            let want = min(chunkBytes, maxBytes - UInt64(data.count))
            let result = Self.dict(hd_read(path, offset, want))
            guard result.kdBool("ok"), let chunk = Self.dataValue(result["data"]), !chunk.isEmpty else { break }
            data.append(chunk)
            offset += UInt64(chunk.count)
            if UInt64(chunk.count) < want { break }
        }
        return data.isEmpty ? nil : data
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

    func hdInt(_ key: String) -> Int {
        if let number = self[key] as? NSNumber { return number.intValue }
        if let value = self[key] as? Int { return value }
        if let string = self[key] as? String { return Int(string) ?? 0 }
        return 0
    }
}
