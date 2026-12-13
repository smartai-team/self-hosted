// Synthetic control samples. No Accessibility permissions, input or network.
@main struct StableControlsTests {
  static func main() {
    typealias Search = StableControls<[String]>
    var search = Search()
    precondition(
      search.observe([], sameWindow: true, protectedInput: false, actionable: false) == .sampleAgain
    )
    precondition(
      search.observe(["A"], sameWindow: true, protectedInput: false, actionable: true)
        == .sampleAgain)
    precondition(
      search.observe(["B"], sameWindow: true, protectedInput: false, actionable: true)
        == .sampleAgain)
    precondition(
      search.observe(["B"], sameWindow: true, protectedInput: false, actionable: true) == .ready)
    var empty = Search()
    for i in 1...4 {
      precondition(
        empty.observe([], sameWindow: true, protectedInput: false, actionable: false)
          == (i < 4 ? .sampleAgain : .unsettled))
    }
    var changed = Search()
    precondition(
      changed.observe(["A"], sameWindow: true, protectedInput: false, actionable: true)
        == .sampleAgain)
    precondition(
      changed.observe(["A"], sameWindow: false, protectedInput: false, actionable: true) == .blocked
    )
    var secure = Search()
    precondition(
      secure.observe(["A"], sameWindow: true, protectedInput: true, actionable: true) == .blocked)
    print("Stable controls, unavailable controls, changed window and protected input passed.")
  }
}
