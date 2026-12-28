import DSConfig
import Darwin
import Foundation

// 录完自动整理 on this Mac: the Agent is started through the user's login shell. When and on what is DSAudio's.
extension MemoTidyRunner {
    // MARK: Starting a process

    /// Starts `launch` as the leader of its own process group (so stopping it stops what it started too), with no
    /// input, its output in `log`, and no other file of the App open. `exit` gets its status on the main thread (128 +
    /// the signal when one ended it).
    static func spawn(_ launch: Launch, directory: URL, log: URL, exit: @escaping (Int32) -> Void) throws -> Job {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes); defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attributes, 0)
        var every = sigset_t(), none = sigset_t()
        sigfillset(&every); sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &every); posix_spawnattr_setsigmask(&attributes, &none)
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions); defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_addchdir_np(&actions, directory.path)
        var environment = ProcessInfo.processInfo.environment
        environment.merge(launch.environment) { $1 }
        let argv = ([launch.executable] + launch.arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid = pid_t()
        let result = posix_spawn(&pid, launch.executable, &actions, &attributes, argv, envp)
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .ENOENT) }

        var ended = false
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        /// `gone`: the system said it exited. It may say so a moment before the status can be read, and says it only once.
        func reap(gone: Bool) {
            guard !ended else { return }
            var status: Int32 = 0
            let found = waitpid(pid, &status, WNOHANG)
            if found == 0, gone { AppEngine.loop.schedule(after: 0.01) { reap(gone: true) } }
            guard found == pid else { return }
            ended = true
            source.cancel()
            let signal = status & 0x7f
            exit(signal == 0 ? (status >> 8) & 0xff : 128 + signal)
        }
        source.setEventHandler { reap(gone: true) }
        source.resume()
        AppEngine.loop.post { reap(gone: false) }   // it may have ended before the source was set up
        return Job {
            guard !ended else { return }
            kill(-pid, SIGTERM)
            AppEngine.loop.schedule(after: 5) { if !ended { kill(-pid, SIGKILL) } }
        }
    }
}
