// design.md §4.4: a process is named by `ProcessID`, a neutral integer, not by `pid_t` (Darwin) or `DWORD` (Windows).
// Process IDs fit in 32 bits on both systems; on macOS this is the same type as `pid_t`, so a Mac call site that still
// says `pid_t` passes one unchanged. XP-113 adds it for the interface tree; the process interfaces use the same type.

/// A running process, as the system numbers it.
public typealias ProcessID = Int32
