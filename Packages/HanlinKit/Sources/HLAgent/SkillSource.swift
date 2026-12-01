import Foundation

/// Resolves a user-selected public source. Repository archives have one outer directory.
public struct SkillSource: Sendable {
    public let downloadURL: URL
    public let repositoryPath: String?

    public init(_ input: String) throws {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              Self.accepts(url) else { throw SkillImport.Failure.invalid("HTTPS URL") }
        let parts = Array(url.pathComponents.dropFirst())
        guard url.host?.lowercased() == "github.com", parts.count >= 2,
              parts.count == 2 || ["tree", "blob"].contains(parts[2]) else {
            downloadURL = url
            repositoryPath = nil
            return
        }
        guard parts.allSatisfy({ SkillImport.validPath($0) && !$0.contains("/") }),
              parts.count == 2 || parts.count >= 4 else { throw SkillImport.Failure.invalid("GitHub path") }
        var archive = URL(string: "https://api.github.com/repos")!
        for part in [parts[0], parts[1], "zipball"] { archive.append(component: part) }
        if parts.count >= 4 { archive.append(component: parts[3]) }
        var path = Array(parts.dropFirst(4))
        if parts.count > 2 && parts[2] == "blob" {
            guard path.last == "SKILL.md" else { throw SkillImport.Failure.invalid("SKILL.md") }
            path.removeLast()
        }
        downloadURL = archive
        repositoryPath = path.joined(separator: "/")
    }

    public static func accepts(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }
}
