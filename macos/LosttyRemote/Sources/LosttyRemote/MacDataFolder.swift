import Foundation

/// The Mac app's data folder as the phone names it over SSH, for use inside
/// double quotes: `Application Support/Wex`, or `Application Support/Lostty`
/// on a Mac whose app is from before the Wex rename (only that one exists).
/// A Mac that moved its folder links Lostty to Wex, so either name works there.
public enum MacDataFolder {
    static let support = "$HOME/Library/Application Support"
    public static let shell = support + #"/$([ -d "\#(support)/Lostty" ] && [ ! -d "\#(support)/Wex" ] && echo Lostty || echo Wex)"#
}
