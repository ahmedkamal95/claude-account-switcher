import Foundation

public struct MCPServer: Codable, Hashable, Identifiable, Sendable {
    public enum Transport: String, Codable, CaseIterable, Sendable { case http, sse, stdio }
    public var name: String
    public var transport: Transport
    public var url: String?
    public var command: String?
    public var args: [String]
    /// Headers (remote) or environment variables (local) that only point at a variable, such as "Bearer ${TOKEN}".
    public var references: [String: String]
    /// Names of the ones that hold a real value. The value itself is never kept by this app.
    public var secretNames: [String]
    public var id: String { name }

    public init(name: String, transport: Transport, url: String? = nil, command: String? = nil, args: [String] = [],
                references: [String: String] = [:], secretNames: [String] = []) {
        self.name = name
        self.transport = transport
        self.url = url
        self.command = command
        self.args = args
        self.references = references
        self.secretNames = secretNames
    }

    public var summary: String {
        transport == .stdio ? ([command ?? ""] + args).joined(separator: " ") : url.flatMap { URL(string: $0)?.host() } ?? url ?? ""
    }

    /// A reason it can't be used, or nil.
    public var problem: String? {
        if name.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) == nil { return "Use only letters, numbers, - and _ in the name." }
        if transport == .stdio { return (command ?? "").isEmpty ? "Enter the command to run." : nil }
        guard let u = url.flatMap(URL.init(string:)), let host = u.host(), !host.isEmpty else { return "Enter a full address, starting with https://." }
        let local = ["localhost", "127.0.0.1", "::1"].contains(host)
        return u.scheme == "https" || (u.scheme == "http" && local) ? nil : "The address must start with https://."
    }

    /// What `claude mcp add-json` expects.
    public func json(values: [String: String]) throws -> Data {
        let extra = references.merging(values.filter { secretNames.contains($0.key) }) { $1 }
        var j: [String: Any] = ["type": transport.rawValue]
        if transport == .stdio {
            j["command"] = command ?? ""
            j["args"] = args
            if !extra.isEmpty { j["env"] = extra }
        } else {
            j["url"] = url ?? ""
            if !extra.isEmpty { j["headers"] = extra }
        }
        return try JSONSerialization.data(withJSONObject: j, options: .sortedKeys)
    }

    /// The servers added for one account, with secret values left out.
    public static func read(_ configFile: URL) -> [MCPServer] {
        guard let data = try? Data(contentsOf: configFile),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let servers = j["mcpServers"] as? [String: [String: Any]] else { return [] }
        return servers.map { name, s in
            let transport = Transport(rawValue: s["type"] as? String ?? "stdio") ?? .http
            let extra = (transport == .stdio ? s["env"] : s["headers"]) as? [String: String] ?? [:]
            let references = extra.filter { $0.value.contains("${") }
            return MCPServer(name: name, transport: transport, url: s["url"] as? String, command: s["command"] as? String,
                             args: s["args"] as? [String] ?? [], references: references,
                             secretNames: extra.keys.filter { references[$0] == nil }.sorted())
        }.sorted { $0.name < $1.name }
    }

    /// Well-known servers, offered as one-click choices.
    public static let catalog: [MCPServer] = [
        // The launcher sets this variable to the account's own GitHub token.
        MCPServer(name: "github", transport: .http, url: "https://api.githubcopilot.com/mcp/",
                  references: ["Authorization": "Bearer ${GITHUB_PERSONAL_ACCESS_TOKEN}"]),
        MCPServer(name: "atlassian", transport: .http, url: "https://mcp.atlassian.com/v1/mcp"),
        MCPServer(name: "figma", transport: .http, url: "https://mcp.figma.com/mcp"),
        MCPServer(name: "linear", transport: .http, url: "https://mcp.linear.app/mcp"),
        MCPServer(name: "notion", transport: .http, url: "https://mcp.notion.com/mcp"),
        MCPServer(name: "sentry", transport: .http, url: "https://mcp.sentry.dev/mcp"),
    ]
}

public struct Plugin: Equatable, Identifiable, Sendable {
    public var id: String
    public var enabled: Bool
    public var hasMCP: Bool
    public var name: String { String(id.split(separator: "@").first ?? "") }
    public var marketplace: String { id.split(separator: "@", maxSplits: 1).dropFirst().first.map(String.init) ?? "" }

    public init(id: String, enabled: Bool, hasMCP: Bool) { self.id = id; self.enabled = enabled; self.hasMCP = hasMCP }

    /// From `claude plugin list --json`. Only ones installed for the whole account, not for one project.
    static func parse(_ data: Data) throws -> [Plugin] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            throw ToolError("Claude Code gave an unexpected plugin list.")
        }
        return list.compactMap { p in
            guard let id = p["id"] as? String, id.contains("@"), p["scope"] as? String == "user" else { return nil }
            return Plugin(id: id, enabled: p["enabled"] as? Bool ?? false, hasMCP: !((p["mcpServers"] as? [String: Any]) ?? [:]).isEmpty)
        }.sorted { $0.id < $1.id }
    }

    /// Where a marketplace comes from, in the form `claude plugin marketplace add` takes.
    static func source(of marketplace: String, in knownFile: URL) -> String? {
        guard let data = try? Data(contentsOf: knownFile),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: [String: Any]],
              let s = j[marketplace]?["source"] as? [String: Any] else { return nil }
        return s["repo"] as? String ?? s["url"] as? String
    }
}
