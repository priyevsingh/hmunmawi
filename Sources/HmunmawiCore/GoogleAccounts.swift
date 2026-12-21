import Foundation

/// Shared local configuration for Google Search Console and Google Cloud Console accounts.
/// Stored outside git at `~/Library/Application Support/Hmunmawi/google-accounts.json` with `0o600` permissions.
public struct GoogleAccountConfig: Codable, Hashable, Sendable {
    public var searchConsoleEmail: String
    public var cloudConsoleEmail: String
    public var defaultCloudProject: String
    public var defaultCloudProjectNumber: String
    public var gcpServiceAccountPath: String
    public var gscServiceAccountPaths: [String: String]
    public var preferAPI: Bool
    public var siteOverrides: [String: String]

    public init(
        searchConsoleEmail: String = "",
        cloudConsoleEmail: String = "",
        defaultCloudProject: String = "",
        defaultCloudProjectNumber: String = "",
        gcpServiceAccountPath: String = "",
        gscServiceAccountPaths: [String: String] = [:],
        preferAPI: Bool = true,
        siteOverrides: [String: String] = [:]
    ) {
        self.searchConsoleEmail = searchConsoleEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        self.cloudConsoleEmail = cloudConsoleEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultCloudProject = defaultCloudProject.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultCloudProjectNumber = defaultCloudProjectNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        self.gcpServiceAccountPath = gcpServiceAccountPath.trimmingCharacters(in: .whitespacesAndNewlines)
        self.gscServiceAccountPaths = gscServiceAccountPaths
        self.preferAPI = preferAPI
        self.siteOverrides = siteOverrides
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            searchConsoleEmail: try c.decodeIfPresent(String.self, forKey: .searchConsoleEmail) ?? "",
            cloudConsoleEmail: try c.decodeIfPresent(String.self, forKey: .cloudConsoleEmail) ?? "",
            defaultCloudProject: try c.decodeIfPresent(String.self, forKey: .defaultCloudProject) ?? "",
            defaultCloudProjectNumber: try c.decodeIfPresent(String.self, forKey: .defaultCloudProjectNumber) ?? "",
            gcpServiceAccountPath: try c.decodeIfPresent(String.self, forKey: .gcpServiceAccountPath) ?? "",
            gscServiceAccountPaths: try c.decodeIfPresent([String: String].self, forKey: .gscServiceAccountPaths) ?? [:],
            preferAPI: try c.decodeIfPresent(Bool.self, forKey: .preferAPI) ?? true,
            siteOverrides: try c.decodeIfPresent([String: String].self, forKey: .siteOverrides) ?? [:]
        )
    }

    public static func isValidEmail(_ email: String) -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !trimmed.contains(" ")
    }
}

public enum GoogleAccountsStore {
    public static let fileName = "google-accounts.json"

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Hmunmawi", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    public static func load(_ url: URL = defaultURL) -> GoogleAccountConfig {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let decoded = try? JSONDecoder().decode(GoogleAccountConfig.self, from: data) else {
            return GoogleAccountConfig()
        }
        return decoded
    }

    public static func save(_ config: GoogleAccountConfig, to url: URL = defaultURL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(config)
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func resolveEmail(
        forHost host: String,
        siteOrProject: String? = nil,
        config: GoogleAccountConfig
    ) -> String? {
        let lowerHost = host.lowercased()
        if let key = siteOrProject?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty,
           let override = config.siteOverrides[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }
        let primary: String
        let fallback: String
        if lowerHost == "console.cloud.google.com" {
            primary = config.cloudConsoleEmail
            fallback = config.searchConsoleEmail
        } else {
            primary = config.searchConsoleEmail
            fallback = config.cloudConsoleEmail
        }
        if !primary.isEmpty { return primary }
        if !fallback.isEmpty { return fallback }
        return nil
    }

    /// Routes Google Search Console and Google Cloud Console URLs to the configured account (`authuser=<email>`)
    /// and adds `project=<defaultCloudProject>` on Cloud Console URLs when missing.
    public static func routeURL(
        _ urlString: String,
        siteOrProject: String? = nil,
        config: GoogleAccountConfig
    ) -> String {
        guard var components = URLComponents(string: urlString),
              components.scheme == "https",
              let host = components.host?.lowercased(),
              host == "search.google.com" || host == "console.cloud.google.com" else {
            return urlString
        }
        var items = components.queryItems ?? []
        var changed = false

        if let email = resolveEmail(forHost: host, siteOrProject: siteOrProject, config: config) {
            items.removeAll { $0.name == "authuser" }
            items.append(URLQueryItem(name: "authuser", value: email))
            changed = true
        }

        if host == "console.cloud.google.com" {
            let hasProject = items.contains { $0.name == "project" && !($0.value ?? "").isEmpty }
            if !hasProject && !config.defaultCloudProject.isEmpty {
                items.append(URLQueryItem(name: "project", value: config.defaultCloudProject))
                changed = true
            }
        }

        guard changed else { return urlString }
        components.queryItems = items
        return components.string ?? urlString
    }
}
