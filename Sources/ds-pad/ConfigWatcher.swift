import Foundation

/// `ConfigWatcher`'s events on macOS: on the folder (an editor's save-as-rename, a new file) and on the file itself
/// (written, grown, deleted, renamed); the file's source is opened again after the file is replaced.
final class KernelFileSource: ConfigFileSource {
    private let path: String
    private var changed: () -> Void = {}
    private var folderSource: DispatchSourceFileSystemObject?, fileSource: DispatchSourceFileSystemObject?
    init(path: String) { self.path = path }

    func start(_ changed: @escaping () -> Void) {
        guard folderSource == nil else { return }
        self.changed = changed
        folderSource = Self.source(URL(fileURLWithPath: path).deletingLastPathComponent().path, [.write]) { [weak self] in self?.folderChanged() }
        armFile()
    }
    func stop() {
        folderSource?.cancel(); folderSource = nil
        fileSource?.cancel(); fileSource = nil
    }
    deinit { folderSource?.cancel(); fileSource?.cancel() }

    private func folderChanged() {
        // The file may have been replaced (renamed over, deleted and written again): watch the new one.
        if fileSource == nil { armFile() }
        changed()
    }
    private func armFile() {
        fileSource?.cancel(); fileSource = nil
        fileSource = Self.source(path, [.write, .extend, .delete, .rename]) { [weak self] in
            guard let self, let source = fileSource else { return }
            if !source.data.intersection([.delete, .rename]).isEmpty { source.cancel(); fileSource = nil; armFile() }
            changed()
        }
    }
    private static func source(_ path: String, _ mask: DispatchSource.FileSystemEvent,
                               _ handler: @escaping () -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
        source.setEventHandler(handler: handler)
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}

extension ConfigWatcher {
    convenience init(path: String, environment: Environment) {
        self.init(path: path, environment: environment, source: KernelFileSource(path: path))
    }
}
