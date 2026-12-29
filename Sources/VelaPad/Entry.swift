import AppKit

@main
struct VelaPad {
    @MainActor static func main() throws {
        // An explicit setup command is separate from ordinary launches and
        // diagnostics. Never undo a later opt-out in macOS Login Items.
        if CommandLine.arguments.contains("--login-status") || CommandLine.arguments.contains("--enable-login") {
            if CommandLine.arguments.contains("--enable-login") {
                guard Bundle.main.bundleURL.pathExtension == "app" else {
                    print("Run --enable-login from the installed VelaPad.app bundle.")
                    exit(1)
                }
                do { try LoginItem.setEnabled(true) }
                catch { print(error.localizedDescription); exit(1) }
            }
            print("VelaPad login item · \(LoginItem.report())")
            return
        }
        if CommandLine.arguments.contains("--check-watcher") {
            try SmokeCheck.watchFixture()
            return
        }
        if CommandLine.arguments.contains("--check-trash") {
            try SmokeCheck.recycleFixture()
            return
        }
        if CommandLine.arguments.contains("--check-legacy") {
            do {
                let apps = Catalog.scan()
                let (grid, board) = try Catalog.legacyLayout(for: apps)
                precondition(board.allIDs.count == apps.count && Set(board.allIDs) == Set(apps.map(\.id)))
                print("PASS · matched \(grid.matched) · missing \(grid.missing) · added \(apps.count - grid.matched) · old pages \(grid.board.pages.count) · old folders \(grid.folders) · final pages \(board.pages.count) · final folders \(board.tiles.filter(\.isFolder).count)")
            } catch {
                print("Legacy grid unavailable · \(error)")
                exit(1)
            }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--check-trackpad") {
            let duration = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Int.init) ?? 10
            if !Trackpad.diagnose(seconds: duration) { exit(1) }
            return
        }
        let application = NSApplication.shared
        if CommandLine.arguments.contains("--benchmark") {
            application.setActivationPolicy(.prohibited)
            SmokeCheck.benchmark()
            return
        }
        if let position = CommandLine.arguments.firstIndex(of: "--check") {
            application.setActivationPolicy(.prohibited)
            let export = CommandLine.arguments.dropFirst(position + 1).first
            try SmokeCheck.run(export: export)
            return
        }
        let delegate = App()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
