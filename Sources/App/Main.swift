import SwiftUI

@main
struct StocksApp: App {
    @State private var store = Store(demo: CommandLine.arguments.contains("--demo"))

    var body: some Scene {
        Window("Stocks", id: "main") {
            RootView()
                .environment(store)
                .frame(minWidth: 760, minHeight: 480)
                .background(WindowSetup())
                // For checking dark mode without changing the whole Mac.
                .preferredColorScheme(CommandLine.arguments.contains("--dark") ? .dark : nil)
                .task { await store.run() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .textEditing) {
                Button("Find Symbol…") { store.sidebar = true; store.searchFocus += 1 }.keyboardShortcut("f")
            }
            CommandGroup(replacing: .sidebar) {
                Button(store.sidebar ? "Hide Sidebar" : "Show Sidebar") { withAnimation(.snappy(duration: 0.18)) { store.sidebar.toggle() } }.keyboardShortcut("\\")
                Button("Refresh") { Task { await store.refresh(force: true) } }.keyboardShortcut("r")
                Divider()
                Button("Portfolio") { store.selection = .portfolio }.keyboardShortcut("0")
                Button(store.style == .line ? "Show Candles" : "Show Line") { store.style = store.style == .line ? .candles : .line }.keyboardShortcut("k")
                Divider()
                ForEach(Array(ChartRange.allCases.enumerated()), id: \.element) { i, r in
                    Button(r.title) { store.range = r }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
                Divider()
            }
        }
    }
}

/// An empty unified toolbar makes the title bar as tall as ours and centers the window buttons in it.
struct WindowSetup: NSViewRepresentable {
    final class V: NSView {
        override func viewDidMoveToWindow() {
            guard let window else { return }
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = NSColor(Color.bg)
            window.isMovableByWindowBackground = false
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

struct RootView: View {
    @Environment(Store.self) private var store
    var body: some View {
        HStack(spacing: 0) {
            if store.sidebar {
                SidebarView().frame(width: 272)
                Rectangle().fill(Color.edge).frame(width: 1)
            }
            Group {
                switch store.selection {
                case .portfolio: PortfolioView()
                case .symbol(let s): StockView(symbol: s).id(s)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Color.ink)
        .background(Color.bg)
        .ignoresSafeArea()
    }
}

/// The strip along the top of the main pane, clear of the window buttons when there's no sidebar.
struct TopBar<Title: View, Tools: View>: View {
    @Environment(Store.self) private var store
    @ViewBuilder var title: Title
    @ViewBuilder var tools: Tools
    var body: some View {
        HStack(spacing: 8) {
            if !store.sidebar {
                IconButton(icon: "sidebar.left", help: "Show Sidebar") { withAnimation(.snappy(duration: 0.18)) { store.sidebar = true } }
            }
            title
            Spacer(minLength: 12)
            tools
        }
        .padding(.leading, store.sidebar ? 20 : 84)
        .padding(.trailing, 14)
        .frame(height: barHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.edge).frame(height: 1) }
    }
}
