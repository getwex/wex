#if os(macOS)
import AppKit
import SwiftUI

/// An explainer page's Ask: a follow-up question typed at its bottom right, sent to the terminal that
/// made the page, which answers on the page. With that terminal gone, a new one in the page's folder.
@MainActor
final class WexPageAsk: ObservableObject {
    let page: URL
    @Published var open = false
    @Published var said: String?
    /// Types a line into the page's terminal: its name, or nil when it's gone.
    var send: (String) -> String? = { _ in nil }
    /// Starts a new terminal in a folder with a first message: its name, or nil.
    var start: (_ folder: String, _ text: String) -> String? = { _, _ in nil }

    init(page: URL) { self.page = page }

    /// Whether `page` was built by the explainer template: it says so in a meta tag near its top.
    nonisolated static func isExplainer(_ page: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: page) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 16_384), let head = String(bytes: data, encoding: .isoLatin1) else { return false }
        return head.range(of: #"<meta[^>]*name=["']?wex-template["']?[^>]*content=["']?explainer"#,
                          options: [.regularExpression, .caseInsensitive]) != nil
    }

    func ask(_ question: String) {
        let text = question.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        let line = "Answer the follow-up on the explainer page \(Ghostty.Shell.quote(page.path)): \(text)"
        if let name = send(line) {
            show("Sent to \(name)")
        } else if let name = start(page.deletingLastPathComponent().path, line) {
            show("Its terminal is gone: asked a new one, \(name)")
        } else {
            show("Couldn't send it")
            return
        }
        open = false
    }

    private func show(_ text: String) {
        said = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            MainActor.assumeIsolated { if self?.said == text { self?.said = nil } }
        }
    }
}

/// Ask at an explainer page's bottom right; open, a one-line field with Send. Enter sends, Esc cancels.
struct WexAskBar: View {
    @ObservedObject var ask: WexPageAsk
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let said = ask.said {
                Text(said).font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary).padding(.horizontal, 6)
                    .transition(.opacity)
            }
            if ask.open {
                TextField("Ask a follow-up about this page", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 12.5))
                    .frame(width: 300)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(Color(losttyHex: 0x0E0C11)))
                    .focused($typing)
                    .onSubmit(send)
                    .backport.onKeyPress(.return) { _ in send(); return .handled }
                    .onExitCommand { close() }
                    // Once it's on screen, so the field, not the page, takes the keys.
                    .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { typing = true } }
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                WexDesignButton(symbol: "xmark", title: "", help: "Cancel (Esc)") { close() }
                WexDesignButton(symbol: "paperplane.fill", title: "Send", on: true, help: "Send the question (Return)") { send() }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            } else {
                WexDesignButton(symbol: "questionmark.bubble", title: "Ask",
                                help: "Ask a follow-up: the terminal that made this page answers on it") {
                    ask.open = true
                }
            }
        }
        .padding(5)
        .background(Capsule().fill(Color(losttyHex: 0x17151B).opacity(0.96)))
        .overlay(Capsule().strokeBorder(WexTheme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        .animation(.easeOut(duration: 0.16), value: ask.open)
        .animation(.easeOut(duration: 0.16), value: ask.said)
        .padding(14)
    }

    private func send() {
        ask.ask(text)
        if !ask.open { text = "" }
    }

    private func close() {
        ask.open = false
        text = ""
    }
}
#endif

#if os(macOS)
extension CanvasController {
    /// A new card in `folder`, its Claude started with `text` as the first message: the card's name.
    /// The command goes in a script file, as `startAgent`'s does: typed, text that isn't ASCII arrives garbled.
    func startClaude(in folder: String, saying text: String) -> String? {
        let scripts = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wex/Agents")
        let script = scripts.appendingPathComponent("\(UUID().uuidString).sh")
        do {
            try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
            try "claude \(Ghostty.Shell.quote(text))\n".write(to: script, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        var config = Ghostty.SurfaceConfiguration()
        config.initialInput = "source \(Ghostty.Shell.quote(script.path))\n"
        let frame = model.placement(size: WexCanvas.agentCardSize, in: scrollView.documentVisibleRect)
        _ = newCard(at: frame, zone: model.zone(for: frame), baseConfig: config, folder: folder)
        return (folder as NSString).lastPathComponent
    }
}
#endif
