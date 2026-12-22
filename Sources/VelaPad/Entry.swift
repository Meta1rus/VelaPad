import AppKit

@main
struct VelaPad {
    @MainActor static func main() throws {
        if let i = CommandLine.arguments.firstIndex(of: "--check-trackpad") {
            let duration = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Int.init) ?? 10
            if !Trackpad.diagnose(seconds: duration) { exit(1) }
            return
        }
        let application = NSApplication.shared
        if let position = CommandLine.arguments.firstIndex(of: "--check") {
            application.setActivationPolicy(.prohibited)
            let export = CommandLine.arguments.dropFirst(position + 1).first
            try SmokeCheck.run(export: export)
            return
        }
        let delegate = App()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
