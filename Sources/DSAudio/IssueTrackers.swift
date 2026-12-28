// IssueTrackers.swift — design VOICE R8: raise a note as an issue on GitLab or GitHub.
//
// A repository is configured by pasting its link. Issues are sent with the `gh` / `glab` command-line tools, using the
// sign-in the user already made there (`gh auth login`, `glab auth login`). DS Control never reads or keeps that sign-in.
// Building the command and reading the link back are pure (tested); running it is the app's (`IssueTracker.runner`).

import DSBase
import DSConfig
import Foundation

package struct MemoRepository: Codable, Equatable {
    package enum Kind: String, Codable { case gitlab, github }
    package var id: String, kind: Kind, host: String, path: String
    package init(id: String, kind: Kind, host: String, path: String) { self.id = id; self.kind = kind; self.host = host; self.path = path }
    package var label: String { "\(kind == .gitlab ? "GitLab" : "GitHub") · \(path)" }
    package var tool: String { kind == .gitlab ? "glab" : "gh" }
    /// The same repository on the tracker, whatever its id here. GitHub and GitLab both ignore case in a path.
    package func same(as other: Self) -> Bool {
        kind == other.kind && host.lowercased() == other.host.lowercased() && path.lowercased() == other.path.lowercased()
    }

    /// `https://github.com/owner/repo` → GitHub; any other host → GitLab (`https://host/group/sub/project`, `/-/…` dropped).
    package static func parse(link: String, id: String = UUID().uuidString) -> MemoRepository? {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        var parts = url.path.split(separator: "/").map(String.init)
        if let dash = parts.firstIndex(of: "-") { parts = Array(parts[..<dash]) }
        if let last = parts.last, last.hasSuffix(".git") { parts[parts.count - 1] = String(last.dropLast(4)) }
        let kind: Kind = host == "github.com" ? .github : .gitlab
        if kind == .github { parts = Array(parts.prefix(2)) }
        let name = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard parts.count >= 2, parts.allSatisfy({ $0 != "." && $0 != ".." && $0.unicodeScalars.allSatisfy(name.contains) }),
              url.port == nil || kind == .gitlab else { return nil }
        return MemoRepository(id: id, kind: kind, host: url.port.map { "\(host):\($0)" } ?? host, path: parts.joined(separator: "/"))
    }
}

/// Design MEMO-MD, MEMO-RICH R7: the note's `![…](图片/name)` and `[…](附件/name)` references, as each tracker can take them.
package enum IssueBody {
    private static let reference = try! NSRegularExpression(pattern: #"(!?)\[([^\]\n]*)\]\(((?:图片|附件)/[^)\s]+)\)"#)   // l10n: data (a name on disk and in note links, never translated)
    /// `replacement` gets the reference's `!`, words and path (`图片/…`, `附件/…`); nil keeps it as written.
    private static func rewrite(_ text: String, _ replacement: (_ bang: String, _ words: String, _ path: String) -> String?) -> String {
        var result = text
        for match in reference.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: result), let bang = Range(match.range(at: 1), in: text),
                  let words = Range(match.range(at: 2), in: text), let path = Range(match.range(at: 3), in: text) else { continue }
            let mark = String(text[bang]), file = String(text[path])
            // An image is shown (`![…](图片/…)`), an attachment linked (`[…](附件/…)`); anything else is just text.
            guard (mark == "!") == file.hasPrefix("图片/"), let new = replacement(mark, String(text[words]), file) else { continue }   // l10n: data (a name on disk and in note links, never translated)
            result.replaceSubrange(whole, with: new)
        }
        return result
    }
    /// The references into one folder (`图片` or `附件`) left out (the lines they were alone on go too); answers how many.
    package static func without(_ text: String, folder: String) -> (text: String, dropped: Int) {
        let marker = "\u{0}"
        var dropped = 0
        let marked = rewrite(text) { _, _, path in
            guard path.hasPrefix(folder + "/") else { return nil }
            dropped += 1; return marker
        }
        guard dropped > 0 else { return (text, 0) }
        let lines = marked.components(separatedBy: "\n")
            .filter { $0.trimmingCharacters(in: .whitespaces) != marker }.map { $0.replacingOccurrences(of: marker, with: "") }
        return (lines.joined(separator: "\n"), dropped)
    }
    /// Each reference with a link (keyed by its path) points there instead; one without becomes a short note in the text.
    package static func replacing(_ text: String, _ links: [String: String]) -> String {
        rewrite(text) { bang, words, path in
            links[path].map { "\(bang)[\(words)](\($0))" } ?? L10n.t(path.hasPrefix("图片/") ? "app.issue.missing.image.status" : "app.issue.missing.file.status", ["name": String(path.dropFirst(3))])   // l10n: data (a name on disk and in note links, never translated)
        }
    }
}

/// Whether a note can be raised on a host with what this computer has: many people have no `gh` and no account, and are
/// told how to get them instead of an error. `failed`: it could not be found out (offline…).
package enum IssueAccess: String { case ready, missing, signedOut, failed }

package enum IssueTracker {
    package static func project(_ repository: MemoRepository) -> String {
        repository.path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? repository.path
    }
    /// `gh api` / `glab api`: the same REST calls as the web API, signed in as the user.
    package static func arguments(_ repository: MemoRepository, title: String, body: String, labels: [String]) -> [String] {
        switch repository.kind {
        case .gitlab:
            return ["api", "--hostname", repository.host, "-X", "POST", "projects/\(project(repository))/issues",
                    "-f", "title=\(title)", "-f", "description=\(body)", "-f", "labels=\(labels.joined(separator: ","))"]
        case .github:
            return ["api", "--hostname", repository.host, "-X", "POST", "repos/\(repository.path)/issues",
                    "-f", "title=\(title)", "-f", "body=\(body)"] + labels.flatMap { ["-f", "labels[]=\($0)"] }
        }
    }
    package static func status(_ repository: MemoRepository) -> [String] { ["auth", "status", "--hostname", repository.host] }
    /// Design MEMO-MD R6: GitLab's project uploads (multipart), for images and attachments alike. GitHub has no upload
    /// API; its images go through `gh issue edit --attach` instead.
    package static func uploadArguments(_ repository: MemoRepository, file: URL) -> [String] {
        ["api", "--hostname", repository.host, "-X", "POST", "projects/\(project(repository))/uploads", "--form", "file=@\(file.path)"]
    }
    /// The project-relative `url` of an upload (`/uploads/<hash>/name.png`), which shows in the project's issues.
    package static func uploadLink(from response: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any],
              let url = object["url"] as? String, url.first == "/", url.dropFirst().hasPrefix("uploads/"), !url.contains(where: { $0.isWhitespace || $0 == ")" }) else { return nil }
        return url
    }
    package static func upload(_ repository: MemoRepository, _ file: URL, done: @escaping (Result<String, Error>) -> Void) {
        guard repository.kind == .gitlab else { done(.failure(MemoError(L10n.t("app.issueTrackers.githubNoFiles.error")))); return }
        runner(repository, uploadArguments(repository, file: file), nil, nil) { result in
            done(result.flatMap { uploadLink(from: $0).map { .success($0) } ?? .failure(MemoError(L10n.t("app.issueTrackers.noFileLink.error"))) })
        }
    }
    /// Design MEMO-RICH R5: gh uploads each image and swaps the text's `图片/…` references for the uploads. The text
    /// comes on standard input, so the paths resolve against the working directory: the notes folder.
    package static func attachArguments(issue: URL, images: [String]) -> [String] {
        ["issue", "edit", issue.absoluteString, "--body-file", "-"] + images.flatMap { ["--attach", $0] }
    }
    package static func attach(_ repository: MemoRepository, _ issue: URL, _ body: String, _ images: [String], _ folder: URL, done: @escaping (Error?) -> Void) {
        guard repository.kind == .github else { done(MemoError(L10n.t("app.issueTrackers.githubOnly.error"))); return }
        runner(repository, attachArguments(issue: issue, images: images), Data(body.utf8), folder) { result in
            if case .failure(let error) = result { done(error) } else { done(nil) }
        }
    }
    /// `web_url` (GitLab) or `html_url` (GitHub).
    package static func link(from response: Data) -> URL? {
        guard let object = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any],
              let text = object["web_url"] as? String ?? object["html_url"] as? String, text.hasPrefix("https://") else { return nil }
        return URL(string: text)
    }
    package static func login(_ repository: MemoRepository) -> String {
        repository.kind == .github ? "gh auth login" : "glab auth login --hostname \(repository.host)"
    }

    /// Loopback, private (10/8, 172.16/12, 192.168/16), link-local, and IPv6 unique-local or link-local addresses.
    package static func isPrivate(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            return parts[0] == 10 || parts[0] == 127 || (parts[0] == 172 && (16...31).contains(parts[1]))
                || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 169 && parts[1] == 254)
        }
        let v6 = address.lowercased().split(separator: "%").first.map(String.init) ?? ""
        return v6 == "::1" || v6.hasPrefix("fc") || v6.hasPrefix("fd") || v6.hasPrefix("fe8") || v6.hasPrefix("fe9") || v6.hasPrefix("fea") || v6.hasPrefix("feb")
    }
    /// Runs the repository's tool (`input` on its standard input, `directory` its working folder) and answers on the
    /// engine: its output, or its own error. The app gives it; until then the tool is not found.
    package static var runner: (_ repository: MemoRepository, _ arguments: [String], _ input: Data?, _ directory: URL?, _ done: @escaping (Result<Data, Error>) -> Void) -> Void = { repository, _, _, _, done in
        done(.failure(MemoError(L10n.t("app.issueTrackers.toolMissing.error", ["tool": repository.tool]))))
    }
    package static func raise(_ repository: MemoRepository, title: String, body: String, labels: [String], done: @escaping (Result<URL, Error>) -> Void) {
        runner(repository, arguments(repository, title: title, body: body, labels: labels), nil, nil) { result in
            done(result.flatMap { data in link(from: data).map { .success($0) } ?? .failure(MemoError(L10n.t("app.issueTrackers.noIssueLink.error"))) })
        }
    }
    /// What `gh` / `glab` say when nobody is signed in, or the sign-in is no longer good. `auth status` says "re-authenticate"
    /// also when it could not reach the host, so that alone proves nothing.
    package static func saysSignedOut(_ text: String) -> Bool {
        let said = text.lowercased()
        return !said.contains("re-authenticate") && ["not logged in", "auth login", "http 401", "no token", "not been authenticated"].contains { said.contains($0) }
    }
    /// What a failed call says about the sign-in; nil: it failed for another reason.
    package static func access(after error: Error, _ repository: MemoRepository) -> IssueAccess? {
        let said = error.localizedDescription
        if said == L10n.t("app.issueTrackers.toolMissing.error", ["tool": repository.tool]) { return .missing }
        return said == signedOut(repository).localizedDescription || saysSignedOut(said) ? .signedOut : nil
    }
    package static func signedOut(_ repository: MemoRepository) -> Error {
        MemoError(L10n.t("app.issueTrackers.notLoggedIn.error", ["tool": repository.tool, "host": repository.host]))
    }
    package static func access(_ repository: MemoRepository, done: @escaping (IssueAccess) -> Void) {
        runner(repository, status(repository), nil, nil) { result in
            switch result {
            case .success: done(.ready)
            case .failure(let error): done(access(after: error, repository) ?? .failed)
            }
        }
    }
    /// Whether the user is signed in to the repository's host; the error says which of the two is missing.
    package static func check(_ repository: MemoRepository, done: @escaping (Error?) -> Void) {
        runner(repository, status(repository), nil, nil) { result in
            if case .failure(let error) = result {
                done(access(after: error, repository) == .missing ? error : signedOut(repository))
            } else { done(nil) }
        }
    }
}
