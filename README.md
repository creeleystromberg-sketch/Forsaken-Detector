# Forsaken Detector

Gift-door contents inspector for the Forsaken **Spectre Express** battle-pass screen
(the three presents labelled `I / II / III`). Payouts on those doors are candy canes
and the Golden Ticket, so the panel is built around exactly those two outcomes.

## What it does

- Watches `PlayerGui` for the pass door screen and dumps its whole subtree on detect.
- Surfaces text, `Image` asset ids, attributes and `ValueBase` values — including nodes
  with `Visible = false`, `Transparency >= 0.99` or zero size, which is where a
  pre-rolled payout would sit.
- Scans replicated state: local `Player` attributes and pass/gift containers in
  `ReplicatedStorage`.
- Logs remote traffic — what leaves on click, what comes back.
- Builds a `door -> payout` history from your own opens, so a fixed layout
  (if one exists) becomes visible after a few runs.
- `F3` forces a full dump of the largest enabled `ScreenGui`, no name matching needed.

## Load

Fastest path — paste into Delta and execute:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/creeleystromberg-sketch/Forsaken-Detector/main/GiftDetector.lua"))()
```

Mirror (same file, `text/x-lua`):

```lua
loadstring(game:HttpGet("https://creeleystromberg-sketch.github.io/Forsaken-Detector/GiftDetector.lua"))()
```

Both CDNs cache for a few minutes. To force the newest copy, append a version
query — every distinct query string is a distinct cache entry:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/creeleystromberg-sketch/Forsaken-Detector/main/GiftDetector.lua?v=2"))()
```

`publish.ps1` does the commit, the push and prints a ready line with a fresh
timestamp in `?v=`:

```powershell
.\publish.ps1 -Message "config: live door patterns"
```

Then in the executor:

```lua
-- F2 collapse panel
-- F3 force-dump the current screen
getgenv().ForsakenDetectorUnload()  -- unload
```

## Reading the output

| Output | Meaning |
| --- | --- |
| `DOOR n` line with a ticket token | payout replicated client-side, open that door |
| `[hidden]` tag | node exists but is not readable — the interesting case |
| `VERDICT: no payout data in this screen` | roll lands server-side on click, nothing to read ahead |
| `remote traffic` block | outgoing pick index and incoming payout payload |

## Tuning

Everything lives in `CONFIG` at the top of `GiftDetector.lua`:

- `Patterns` — door-screen container names
- `RewardTokens` — payout vocabulary (kept to candy / ticket on purpose)
- `DoorLabels` — spellings used to bind a payout blob to a door index
- `AutoPick` — off by default; fires the door scored as holding a ticket
- `PollInterval`, `MaxNodes`, `MaxDepth`, `HistorySize` — bounds

If the panel stays empty while the doors are on screen, press `F3` before touching
`Patterns`. If `F3` works, copy the container's real name from its first output line
into `Patterns`.

## Notes

Roblox's client runs under Hyperion; the DataModel is not reachable by external
process memory reads. Everything here runs inside the client via an executor.

## License

Private research tooling. Not for redistribution.
