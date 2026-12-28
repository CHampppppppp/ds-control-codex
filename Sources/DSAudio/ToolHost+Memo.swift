import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B9: what `dsctl memo` reads and changes, from the notes session the page uses (`MemoSession.shared`), so
/// a note written here is the one the page shows and its own saves check the same time of change. Each write keeps
/// what the note said as a version first (`MemoVersions`).
extension StoreToolHost: CLIMemoService {
    private var session: MemoSession { MemoSession.shared }

    package var memoState: CLIMemoState {
        let s = session
        return CLIMemoState(folder: s.store.folder.path, repositories: s.repositories.map { Self.repository($0) }, feedback: s.feedback,
                            raising: s.raising.sorted())
    }
    package static func repository(_ r: MemoRepository) -> CLIMemoRepository {
        CLIMemoRepository(id: r.id, kind: r.kind.rawValue, host: r.host, path: r.path, builtIn: r == MemoSession.feedbackRepository)
    }
    package var memoNotes: [CLIMemoNote] { session.store.list().map { CLIMemoNote(name: $0.name, note: $0.parsed, modified: $0.modified) } }
    package func memoStored(_ paths: [String]) -> Set<String> { Set(paths.filter { session.store.stored($0) != nil }) }

    package func memoWrite(_ name: String, title: String, tags: [String], text: String, unchangedSince: Double) throws -> CLIMemoWritten {
        do {
            let written = try session.write(name, title: title, tags: tags, text: text, modified: unchangedSince)
            let read = try session.store.read(written.name)
            return CLIMemoWritten(note: CLIMemoNote(name: written.name, note: read.parsed, modified: read.modified), version: written.version)
        } catch is MemoStore.Conflict {
            throw CLIMemoConflict(modified: (try? session.store.read(name).modified) ?? 0)
        }
    }
    package func memoVersions(_ id: String) -> [CLIMemoVersion] {
        session.versions.list(id).map { CLIMemoVersion(number: $0.number, saved: $0.saved, note: MemoNote.parse($0.file)) }
    }
    package func memoRemove(_ name: String) throws { try session.trash(name) }
    package func memoRaise(_ name: String, to repository: String, done: @escaping (String?, String?, String?) -> Void) throws {
        try session.raise(name, to: repository, done: done)
    }
    package func memoAddRepository(_ link: String, done: @escaping (Result<CLIMemoRepository, CLIMemoRepositoryFailure>) -> Void) {
        guard let parsed = MemoRepository.parse(link: link) else { done(.failure(.badLink)); return }
        session.addRepository(link: link) { result in
            switch result {
            case .success(let r): done(.success(Self.repository(r)))
            case .failure(let error):
                if error.localizedDescription == L10n.t("app.issueTrackers.toolMissing.error", ["tool": parsed.tool]) { done(.failure(.toolMissing(parsed.tool))) }
                else { done(.failure(.signedOut(parsed.tool, parsed.host, IssueTracker.login(parsed)))) }
            }
        }
    }
    package func memoRemoveRepository(_ id: String) { session.deleteRepository(id) }
    package func memoSetFolder(_ path: String) { session.setFolder(URL(fileURLWithPath: path, isDirectory: true)) }
}
