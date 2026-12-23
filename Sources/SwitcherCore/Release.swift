import CryptoKit
import Foundation

/// A published version, as GitHub describes it.
public struct Release: Equatable, Sendable {
    public var version: String
    public var notes: String
    public var page: URL
    /// The app in a zip. macOS wouldn't let the app read a disk image without asking.
    public var zip: URL
    public var size: Int
    /// GitHub works this out when the file is uploaded.
    public var sha256: String

    public static let largest = 200 * 1024 * 1024

    public static func parse(_ data: Data) throws -> Release {
        struct Answer: Decodable {
            struct Asset: Decodable { var name: String; var size: Int; var digest: String?; var browser_download_url: URL }
            var tag_name: String; var body: String?; var html_url: URL; var draft: Bool; var prerelease: Bool; var assets: [Asset]
        }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data), !a.draft, !a.prerelease else {
            throw ToolError("GitHub gave an answer the app doesn't understand.")
        }
        let version = a.tag_name.hasPrefix("v") ? String(a.tag_name.dropFirst()) : a.tag_name
        guard !numbers(version).isEmpty else { throw ToolError("The newest version has no version number.") }
        guard let f = a.assets.first(where: { $0.name.hasSuffix(".zip") }) else { throw ToolError("Version \(version) has no update file.") }
        guard let digest = f.digest, digest.hasPrefix("sha256:"), digest.count == 71 else {
            throw ToolError("Version \(version) has no checksum, so it can't be installed safely.")
        }
        guard f.size > 0, f.size <= largest else { throw ToolError("The download has an unexpected size.") }
        return Release(version: version, notes: a.body ?? "", page: a.html_url, zip: f.browser_download_url, size: f.size,
                       sha256: String(digest.dropFirst(7)).lowercased())
    }

    public func isNewer(than current: String) -> Bool {
        var a = Self.numbers(version), b = Self.numbers(current)
        while a.count < b.count { a.append(0) }
        while b.count < a.count { b.append(0) }
        return b.lexicographicallyPrecedes(a)
    }

    /// Empty when the text isn't a plain version like 1.2.3.
    static func numbers(_ v: String) -> [Int] {
        let parts = v.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.contains(nil) ? [] : parts.compactMap { $0 }
    }

    public func matches(_ file: URL) throws -> Bool {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return data.count == size && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }
}
