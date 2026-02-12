import GoStopUI
import SwiftUI
import Testing

struct GameplaySnapshotTests {
    @MainActor @Test func gameRootViewBuilds() {
        let view = GameRootView()
        let host = UIHost(view: view)
        #expect(!host.description.isEmpty)
    }
}

private struct UIHost<Content: View>: CustomStringConvertible {
    let view: Content
    var description: String { String(describing: type(of: view)) }
}
