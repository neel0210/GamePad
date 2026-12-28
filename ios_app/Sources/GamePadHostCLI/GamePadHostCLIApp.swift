#if os(macOS)
import SwiftUI
import GamePadHost

@main
struct GamePadHostCLIApp: App {
    var body: some Scene {
        GamePadHostMainScene()
    }
}
#else
@main
enum GamePadHostCLIUnsupported {
    static func main() {}
}
#endif
