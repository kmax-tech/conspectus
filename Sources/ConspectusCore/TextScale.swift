import Foundation

/// The session-wide text size (⌘+ / ⌘− / ⌘0): one factor for everything set
/// in type — terminal panes, listings, source and rendered markdown in the
/// preview — so the panes keep their size relation while they grow together.
///
/// Counted in whole steps of `stepPercent` from the configured sizes
/// (`CONSPECTUS_FONT_SIZE`, `CONSPECTUS_MD_FONT_SIZE`) instead of multiplying
/// a factor each time: ten presses up and ten down land exactly on 100 %
/// again, and ⌘0 is simply step 0.
public struct TextScale: Equatable, Sendable {
    /// One ⌘+ / ⌘− press, in percent of the configured size.
    public static let stepPercent = 10
    /// Smallest and largest step: 50 % … 300 %. Below, a 14 pt terminal font
    /// is unreadable; above, a pane holds too few columns for yazi to draw.
    public static let minSteps = -5
    public static let maxSteps = 20

    /// The configured sizes, unscaled.
    public static let standard = TextScale(steps: 0)

    public let steps: Int

    /// Steps outside `minSteps…maxSteps` stop at the limit — deliberate: a
    /// further ⌘+ at the largest size is the normal end of the range, not an
    /// error.
    public init(steps: Int) {
        self.steps = min(max(steps, TextScale.minSteps), TextScale.maxSteps)
    }

    /// The size in percent of the configured one (100 = unscaled).
    public var percent: Int { 100 + steps * TextScale.stepPercent }

    /// The multiplier for a point size.
    public var factor: Double { Double(percent) / 100 }

    /// One step up / down; unchanged at the limit.
    public var larger: TextScale { TextScale(steps: steps + 1) }
    public var smaller: TextScale { TextScale(steps: steps - 1) }
}
