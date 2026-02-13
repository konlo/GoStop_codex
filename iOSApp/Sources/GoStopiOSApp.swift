import Foundation
import SwiftUI
import GoStopUI

@main
struct GoStopiOSApp: App {
    private let environment = ProcessInfo.processInfo.environment

    private var bridgeModeEnabled: Bool {
        guard let flag = environment["GOSTOP_BRIDGE_MODE"]?.lowercased() else { return false }
        return flag == "1" || flag == "true" || flag == "yes" || flag == "on"
    }

    var body: some Scene {
        WindowGroup {
            if bridgeModeEnabled {
                BridgeSyncedGameRootView(
                    config: BridgeSyncConfig.fromEnvironment(environment)
                )
            } else {
                GameRootView()
            }
        }
    }
}
