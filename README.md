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

```lua
-- executor -> Execute, while sitting in the lobby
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
