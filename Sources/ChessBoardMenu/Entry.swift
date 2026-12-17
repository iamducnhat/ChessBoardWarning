import AppKit

@main
enum ChessBoardMenuMain {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = MenuController()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
