import AppKit

// `--snapshot <dir>` renders the main screens to PNG files with sample tasks and exits.
// It is how the layout is checked without a person at the screen.
if let flag = CommandLine.arguments.firstIndex(of: "--snapshot") {
    let next = CommandLine.arguments.index(after: flag)
    let dir = next < CommandLine.arguments.endIndex ? CommandLine.arguments[next] : "."
    Snapshot.run(into: URL(fileURLWithPath: dir))
} else {
    ParabolaApp.main()
}
