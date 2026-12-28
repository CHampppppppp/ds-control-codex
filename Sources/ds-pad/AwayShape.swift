import CoreGraphics

/// SHAPE-10 (design.md §3.17 「圆角阶梯」, check S9): the one corner native code still rounds over other apps, the memo
/// panel's shell: the page's `--round-panel` (ui/src/theme/lift.css), same name, same value. Everything else there is
/// drawn by its page. `AwayShapeTests` holds the files to that.
enum AwayShape {
    static let panel: CGFloat = 16
}
