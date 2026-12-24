# To do

- [ ] **1. Candlestick charts and indicators.** Each one can be turned on or off.
  - [ ] Candlesticks
  - [ ] Moving average
  - [ ] EMA
  - [ ] Volume along the bottom
  - Note: basic candles exist already (⌘K, or the chart button in the header, which bug 2 blocks). Volume shows only with candles and can't be turned off.
- [ ] **2. Bug: none of the buttons in the header are clickable.**
  - Suspect: the empty `NSToolbar` added in `WindowSetup` (`Sources/App/Main.swift`) sits over the header and takes the clicks. Test with real mouse clicks. Accessibility presses skip the problem, which is how it was missed.
- [ ] **3. Bug: some values at the top of the portfolio are missing.** The table looks right, but "Open positions" shows "— (—)".
  - Suspect: `Summary` leaves out the total return if any holding has no cost. Look for a table row with "—" under Avg cost, then find out whether Robinhood sends that cost under another name.
- [ ] **4. More metrics.**
  - [ ] P/E (already in the stats on the stock page; decide whether it should also go somewhere else)
  - [ ] Forward P/E
  - [ ] Price targets
