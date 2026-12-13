// Local observations only. The companion asks for a single proposal after
// two matching samples with usable controls, and never acts on its own.
struct StableControls<Controls: Equatable> {
  enum Decision { case sampleAgain, ready, blocked, unsettled }
  static var limit: Int { 4 }
  private(set) var samples = 0
  private var last: Controls?

  mutating func observe(
    _ controls: Controls, sameWindow: Bool, protectedInput: Bool, actionable: Bool
  ) -> Decision {
    guard sameWindow, !protectedInput else { return .blocked }
    guard samples < Self.limit else { return .unsettled }
    samples += 1
    if actionable && last == controls { return .ready }
    last = actionable ? controls : nil
    return samples < Self.limit ? .sampleAgain : .unsettled
  }
}
