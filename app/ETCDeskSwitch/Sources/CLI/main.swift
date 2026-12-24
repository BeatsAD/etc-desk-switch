import AppKit
import Foundation

if CLIHandler.shouldHandle(arguments: CommandLine.arguments) {
    let code = CLIHandler.run(arguments: CommandLine.arguments)
    exit(code)
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
