import AppKit

@main
struct OrdivoMain {
    @MainActor
    static func main() {
        // Headless native MCP JSON-RPC 2.0 server over stdio when invoked with --mcp
        if CommandLine.arguments.contains("--mcp") {
            OrdivoMCPServer.runStdioLoop()
            return
        }
        let app = NSApplication.shared
        let delegate = OrdivoAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
