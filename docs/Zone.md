# Zone

Enter and exit detection for players, parts, models or anything else that has a position.

```lua
local zone = Zone.new(workspace.ShopArea, { ExitPadding = 1 })
zone:TrackPlayers()
zone.Entered:Connect(function(player) openShop(player) end)
zone.Exited:Connect(function(player) closeShop(player) end)
```

## Shapes

| Shape | Notes |
| --- | --- |
| A `BasePart` | Follows the part as it moves. The zone is destroyed when the part is. Ball-shaped `Part`s are spheres; every other part is treated as its box |
| `{ CFrame = cf, Size = size }` | A fixed, possibly rotated, box |
| `{ Position = p, Radius = r }` | A fixed sphere |

## How it works

- Tracked items are point-tested every `Interval` seconds (default 0.1) on Heartbeat, or whenever you call `zone:Step()` (set `AutoUpdate = false` for full control).
- A cheap bounding-sphere distance check rejects far-away items before the exact box test runs.
- **ExitPadding** adds hysteresis. An item that's inside only exits once it's more than `ExitPadding` studs outside the zone, which stops events flickering at the edges. Entering always uses the real boundary.
- Events fire after every item has been evaluated, in tracking order, so handlers can safely call Track or Untrack.
- If an item has no position (for example, a player with no character), it counts as outside.
- `Interval` is an average: a zone updates on the first frame after each interval has passed, and the remainder carries over. After a long hitch it updates once, not once per missed interval.

## Many zones: share a scheduler

By default each zone has its own Heartbeat connection and reads every item's position itself. When many zones track the same players, give them one scheduler:

```lua
local scheduler = Zone.Scheduler.new({ Budget = 0.5 }) -- at most about 0.5 ms per frame

for _, part in workspace.Zones:GetChildren() do
	local zone = Zone.new(part, { Scheduler = scheduler, Interval = 0.25 })
	zone:TrackPlayers()
end
```

- **One Heartbeat connection** for all its zones. Each zone keeps its own `Interval`.
- **One position read per item per frame**, shared by every zone that tracks it. If a zone fires events, positions are read again afterwards, because a handler may have teleported someone. Positions from your own `getPosition` callbacks are never shared.
- **`Budget`** limits the milliseconds spent per frame, event handlers included. Zones that don't fit wait for the next frame and then go first, so every zone gets its turn; under constant overload they update less often than their `Interval`. The limit is checked after each zone, so one slow handler can exceed it. At least one zone runs per frame.
- Events are the same, in the same order, as with separate zones (unless the budget defers some).
- `scheduler:Destroy()` stops the updates. Its zones stay usable through `zone:Step()`.

With every zone due in the same frame and 50 tracked Parts, a scheduler took 0.26 ms instead of 0.41 for 50 zones, and 2.8 ms instead of 5.3 for 500 ([Benchmarks](Benchmarks.md#zone-scheduler-unreleased)).

## Types

`Zone.new` returns a zone that tracks anything. Annotate it to have `Track`, `Entered`, `Exited` and `GetInside` checked:

```lua
local shop: Constella.Zone<Player> = Zone.new(workspace.ShopArea)
shop.Entered:Connect(function(player) print(player.UserId) end) -- player: Player
```

## Item positions

| Item | Position |
| --- | --- |
| `Player` | The character's `HumanoidRootPart` |
| `BasePart` | `Position`. The item is untracked automatically when it's destroyed |
| `Model` | `GetPivot().Position` |
| `Attachment` | `WorldPosition` |
| anything else | `zone:Track(item, function() return position end)` |

## API

| Member | Description |
| --- | --- |
| `Zone.new(shape, { Interval?, ExitPadding?, AutoUpdate?, Scheduler?, OnError? }?)` | |
| `zone.Entered` / `zone.Exited` | [Signals](Signal.md) that receive the item |
| `zone:Track(item, getPosition?)` / `zone:Untrack(item)` | Untracking an item that's inside fires `Exited` |
| `zone:TrackPlayers()` | Tracks all current and future players, and untracks them when they leave |
| `zone:Contains(position, padding?)` | |
| `zone:IsInside(item)` / `zone:GetInside()` | |
| `zone:Step()` | Evaluates now |
| `zone:Destroy()` | Stops everything. `Exited` is **not** fired for items that were inside |
| `Zone.Scheduler.new({ Budget?, AutoUpdate?, Metrics? }?)` | `Metrics` is a [Debug](Debug.md#what-constella-records) metrics object |
| `scheduler:Step(deltaTime)` | Advances its clock and updates the due zones. Only needed with `AutoUpdate = false` |
| `scheduler:GetStats()` | `{ Zones, Frames, Steps, Deferred, CacheHits, TotalMs, MaxFrameMs }`. `Deferred` counts the times a due zone had to wait for the next frame |
| `scheduler:Destroy()` | |
| `Zone.Scheduler.is(value)` | |

## Limitations

Zones test points, not volumes: a part counts as inside when its *position* is inside. Mesh and union shapes aren't supported; use a box or sphere that covers the area. Every zone tests every item it tracks, with or without a scheduler. A spatial index for hundreds of zones is a possible future addition.
