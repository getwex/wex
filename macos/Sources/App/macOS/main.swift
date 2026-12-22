import AppKit
import Cocoa
import GhosttyKit

// Initialize Ghostty global state. We do this once right away because the
// CLI APIs require it and it lets us ensure it is done immediately for the
// rest of the app.
if ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) != GHOSTTY_SUCCESS {
    Ghostty.logger.critical("ghostty_init failed")

    // We also write to stderr if this is executed from the CLI or zig run
    switch Ghostty.launchSource {
    case .cli, .zig_run:
        let stderrHandle = FileHandle.standardError
        stderrHandle.write(
            "Wex failed to initialize! If you're executing Wex from the command line\n" +
            "then this is usually because an invalid action or multiple actions were specified.\n" +
            "Actions start with the `+` character.\n\n" +
            "View all available actions by running `wex +help`.\n")
        exit(1)

    case .app:
        // For the app we exit immediately. We should handle this case more
        // gracefully in the future.
        exit(1)
    }
}

// This will run the CLI action and exit if one was specified. A CLI
// action is a command starting with a `+`, such as `ghostty +boo`.
ghostty_cli_try_action()

// The app's bundle identifier changed with the Lostty rename. Bring the old
// preferences over before AppKit or anything else reads UserDefaults.
LegacySettingsMigration.runIfNeeded()

// The data folders moved to Wex names with the Wex rename. Move them before
// anything reads them, such as the restart handoff window restoration peeks.
DataFolderMigration.runIfNeeded()
// The CLI signs with it, so it has to be there before any terminal is.
_ = CommandSignature.key

_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
