// IssueTrackers.swift — running `gh` / `glab` on this Mac. What to ask them and reading their answers is DSAudio's.

import CFNetwork
import Foundation

extension IssueTracker {
    /// Apps opened from the Dock do not get the shell's PATH, so look where Homebrew and installers put them.
    static func locate(_ tool: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/bin", "/usr/bin"]
            .map { URL(fileURLWithPath: $0).appendingPathComponent(tool) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
    /// The tools read proxies from the environment only; give them the system's, with its exceptions (so a company
    /// GitLab listed there stays direct). Design MEMO-RICH R5: a host that resolves to a private-network address (a
    /// self-hosted GitLab) always goes direct; the system's exceptions match it by address, which the tools never see.
    static func environment(for host: String, resolve: (String) -> [String] = addresses) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        if let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
           settings["HTTPSEnable"] as? Int == 1, let proxy = settings["HTTPSProxy"] as? String, let port = settings["HTTPSPort"] as? Int {
            for key in ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy"] { environment[key] = "http://\(proxy):\(port)" }
            let exceptions = (settings["ExceptionsList"] as? [String] ?? []).map { $0.hasPrefix("*.") ? String($0.dropFirst()) : $0.hasPrefix("*") ? String($0.dropFirst()) : $0 }
            environment["NO_PROXY"] = (exceptions.filter { !$0.contains("*") } + ["localhost", "127.0.0.1"]).joined(separator: ",")
        }
        let name = host.split(separator: ":").first.map(String.init) ?? host
        if resolve(name).contains(where: isPrivate) {
            environment["NO_PROXY"] = (((environment["NO_PROXY"] ?? environment["no_proxy"]).map { [$0] } ?? []) + [name]).joined(separator: ",")
        }
        if let direct = environment["NO_PROXY"] { environment["no_proxy"] = direct }
        return environment
    }
    /// The host's addresses as text (IPv4 and IPv6); empty when it does not resolve.
    static func addresses(_ host: String) -> [String] {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var found: [String] = [], node: UnsafeMutablePointer<addrinfo>? = first
        while let entry = node?.pointee {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if let address = entry.ai_addr, getnameinfo(address, entry.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                found.append(String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
            node = entry.ai_next
        }
        return found
    }
    /// Runs the repository's tool off the main thread; answers stdout, or the tool's own error.
    static func run(_ repository: MemoRepository, _ arguments: [String], input: Data? = nil, directory: URL? = nil, done: @escaping (Result<Data, Error>) -> Void) {
        let tool = repository.tool
        guard let executable = locate(tool) else {
            done(.failure(MemoError(L10n.t("app.issueTrackers.toolMissing.error", ["tool": tool])))); return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process(), output = Pipe(), errors = Pipe(), feed = Pipe()
            process.executableURL = executable; process.arguments = arguments; process.environment = environment(for: repository.host)
            if let directory { process.currentDirectoryURL = directory }
            process.standardOutput = output; process.standardError = errors; process.standardInput = input == nil ? FileHandle.nullDevice : feed
            let result: Result<Data, Error>
            do {
                try process.run()
                if let input { feed.fileHandleForWriting.write(input); try? feed.fileHandleForWriting.close() }
                let data = output.fileHandleForReading.readDataToEndOfFile(), message = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                result = process.terminationStatus == 0 ? .success(data)
                    : .failure(MemoError(String(decoding: message.isEmpty ? data : message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).prefix(300).description))
            } catch { result = .failure(MemoError(L10n.t("app.issueTrackers.toolFailed.error", ["tool": tool, "error": error.localizedDescription]))) }
            AppEngine.loop.post { done(result) }
        }
    }
}
