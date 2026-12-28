import DSBase
import DSConfig
import Foundation

/// Configurations and folders for tests. `value`, which fails a test, is in each test target (this one has no XCTest).
enum ConfigFixture {
    static func resolve(_ json: String, _ args: [String] = []) -> Configuration.Resolution {
        Configuration.resolve(data: Data(json.utf8), arguments: args)
    }
    /// A new folder under the build folder, for this user only, as a configuration's folder has to be.
    static func directory() throws -> URL {
        let url = URL(fileURLWithPath: Paths.currentFolder)
            .appendingPathComponent(".build/configuration-tests/\(UUID().uuidString)")
        try Files.makePrivateFolder(url.path)
        return url
    }
    /// The real files, with the folder the tests run in as the one that is trusted.
    static var files: ConfigurationFileSystem { ConfigurationFileSystem(trusting: Paths.currentFolder) }
}

enum Repository {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}
