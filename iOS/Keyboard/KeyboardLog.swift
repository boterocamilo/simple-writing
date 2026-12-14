import os

/// Logging for the keyboard. Subsystem `app.simplewrite.keyboard`. Read lengths, timings, memory and engine
/// decisions only: no text the user typed is ever logged.
enum KeyboardLog {
    static let reader = Logger(subsystem: "app.simplewrite.keyboard", category: "reader")
    static let checker = Logger(subsystem: "app.simplewrite.keyboard", category: "checker")
    static let apply = Logger(subsystem: "app.simplewrite.keyboard", category: "apply")

    /// Memory the process may still use, in MB, from `os_proc_available_memory()`.
    static var freeMemoryMB: Int { os_proc_available_memory() / 1_048_576 }
}
