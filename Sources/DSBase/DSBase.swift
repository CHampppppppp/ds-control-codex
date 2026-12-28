// DSBase: what every shared module stands on.
//
// Locks, SHA-256 and HMAC, strict JSON values and canonical output, the path types, atomic files and file identity,
// deterministic math and small tools. It depends on Foundation only (its Windows half also names the system's own
// module, WinSDK, for the calls Foundation brings along on macOS), and it is the one shared module that may branch on
// the system.
//
// XP-103 fills it step by step. In it so far:
//   SHA256.swift          SHA256, HMACSHA256
//   JSONValue.swift       JSONValue: the strict reader and the canonical form
//   JSONFoundation.swift  NSNumber.isJSONBoolean, and the canonical form of Foundation's values
//   DMath.swift           DMath: exp, log, pow, sin and the rest, the same bits on every system
//   Files.swift           Files: what a path names, whole-file reads, private files and folders
//   FilesPOSIX.swift      its macOS half
//   FilesWindows.swift    its Windows half
//   Lock.swift            Lock: a lock that owns what it guards (an unfair lock on macOS, a slim lock on Windows)
//   Paths.swift           Paths: the home folder, absolute or not, `~`, standardizing, the parent (Foundation's calls on macOS)
//   Runtime.swift         Runtime.underTest: whether XCTest is loaded, on both systems
