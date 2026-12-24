# Stocks

A small, native stocks app for macOS. A watchlist, a good chart, and your Robinhood positions. No news.

## Build

```bash
scripts/app.sh --release
```

This makes `dist/Stocks.app`. Without `--release` it makes a quicker debug build in `build/`. `scripts/test.sh` runs the tests. Only Apple's Command Line Tools are needed, with no packages and no Xcode project. The app needs macOS 15 and Apple silicon.

To try the portfolio with made-up holdings:

```bash
open -n build/Stocks.app --args --demo
```

## Keys

| Key | Does |
| --- | --- |
| ⌘F | Search. Return opens the match, + adds it to the watchlist |
| ↑ ↓ | Move through the list |
| ⌘1 to ⌘8 | 1D, 1W, 1M, 3M, YTD, 1Y, 5Y, Max |
| ⌘K | Line or candles |
| ⌘0 | Portfolio |
| ⌘\ | Sidebar |
| ⌘R | Refresh |

Drag across the chart to measure between two points. Drag rows to reorder them. Click a row's percentage to switch it to the change or market cap.

## Data

Prices come from Yahoo Finance's public endpoints. They need no key, but they are unofficial, can change without notice, and are delayed for some exchanges.

Positions come from Robinhood's official server at `agent.robinhood.com`, the one it offers to AI agents. You sign in on Robinhood's site, and the tokens stay in your Mac's Keychain. That server can also place orders, so `MCPClient` refuses every tool but four that read: accounts, portfolio, stock positions and crypto positions. Robinhood doesn't document its response fields. If one can't be read, the app says so and offers to copy the field names, without their values.

To price your positions, the app asks Yahoo for their symbols. It never sends quantities or account details.

Options and realized profit aren't shown yet.
