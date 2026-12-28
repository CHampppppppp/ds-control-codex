// Geometry (XP-109, corrected on macOS): Foundation's CGPoint, CGSize and CGRect, whole, on every system.
//
// On Windows Foundation declares these types itself, conformances included. On macOS Foundation only passes on the C
// structs; that they are Equatable and Codable, and `CGRect.contains` and the like, are in CoreGraphics. Shared code
// may not import that (PlatformBoundaryTests), so DSBase does, and passes on these three types and nothing else.
// A shared file that compares or encodes geometry imports DSBase.
#if os(macOS)
@_exported import struct CoreGraphics.CGPoint
@_exported import struct CoreGraphics.CGSize
@_exported import struct CoreGraphics.CGRect
#endif
