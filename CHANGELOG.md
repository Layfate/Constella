# Changelog

All notable changes follow [Semantic Versioning](https://semver.org). Until 1.0.0, minor versions (0.x) may contain breaking changes.

## 0.5.0 — 2026-12-22

A shared scheduler for games with many zones, zone intervals that no longer drift, and stats for Zone and Replication.

### Added
- **`Zone.Scheduler`**: zones created with `{ Scheduler = scheduler }` share one Heartbeat connection and one position read per item per frame. `Budget` limits the milliseconds spent per frame; zones that don't fit go first in the next one. Events fire in the same order as with separate zones. See [Zone](https://github.com/Layfate/Constella/blob/main/docs/Zone.md#many-zones-share-a-scheduler).
- **`Zone<T>`**: annotate a zone (`Constella.Zone<Player>`) to type-check `Track`, `Entered`, `Exited` and `GetInside`. Without an annotation a zone tracks anything, as before.
- **`GetStats()`** on `Zone.Scheduler`, `Replication.Server` and `Replication.Client`, and a **`Metrics`** option on the scheduler and the Replication server that records the same into a `Debug.Metrics` object. See [Debug](https://github.com/Layfate/Constella/blob/main/docs/Debug.md#what-constella-records).
- **Types:** `ZoneScheduler`, `ZoneSchedulerOptions`, `ZoneSchedulerStats`, `ReplicationServerStats` and `ReplicationClientStats` (89 root types).
- **Tests:** 27 more (414), with the enter and exit tests also run through a scheduler, and 2 more type tests that must fail (13).
- **Benchmarks:** 10, 50 and 500 zones in one frame, separate against scheduled, and tracking and untracking 1,000 items.

### Fixed
- **Zone:** every update restarted the interval, so each period was up to a frame too long: `Interval = 0.1` at 25 frames per second updated 8.3 times a second instead of 10. The remainder now carries over.

### Performance
- **Zone:** `Untrack` no longer searches and shifts the list of tracked items. Tracking and untracking 1,000 items takes about a third less time (−33% [−56, −10]).
- **Zone:** with every zone due in the same frame, a scheduler takes 23% less time than separate zones in 0.4.0 for 10 zones and 8 Parts, 37% less for 50 zones and 50 Parts, and 46% less for 500 zones and 50 Parts. Existing Zone and Replication cases pass the regression gate ([Benchmarks](https://github.com/Layfate/Constella/blob/main/docs/Benchmarks.md#zone-scheduler-050)).

### Upgrade notes
- Zones now update as often as their `Interval` says, which is slightly more often than before. Code that counted on the longer period (say, damage dealt per `Step`) should use elapsed time instead.

## 0.4.0 — 2026-11-20

Typed Network contracts, typed Data writes, two client-side memory leaks fixed, and type tests that fail when a type silently becomes `any`. Every addition is opt-in; existing code runs unchanged. See the [implementation roadmap](https://github.com/Layfate/Constella/blob/main/docs/ImplementationRoadmap.md) for the plan this release follows.

### Added
- **Network contracts** (`Network.Contract`, `server:EventOf` / `FunctionOf`, `client:EventOf` / `FunctionOf`): declare a namespace's endpoints once in a shared module, with each endpoint's argument Schema and its types (`Constella.ContractEvent<T...>`, `Constella.ContractFunction<A..., R...>`). The server's handler and `Authorize`, its `Fire` calls, and the client's `Fire`, `Invoke` and `Connect` are then type-checked against the same declaration. At runtime a contract endpoint *is* the endpoint `Event`/`Function` creates, behind the same five gates: a request costs the same as through a plain endpoint (measured below). Rate limits, payload limits and `Authorize` stay in the server's config; a `Schema` there is refused. Contracts are frozen, refuse foreign namespaces and hand-made tables, and copy their Schemas so later edits can't change what the server validates. See [Network](https://github.com/Layfate/Constella/blob/main/docs/Network.md#contracts-typed-endpoints).
- **`profile:Mutate(fn, { Keys? }?)`**: edits `profile.Data` through a function that receives it with its real type, so misspelt fields and wrong value types are type errors. `Changed` fires once per changed top-level key; keys holding tables count as changed whenever compared, so in-place edits are never missed. `Keys` limits the comparison for large profiles. If `fn` raises, its edits are still reported before the error is re-raised.
- **`Validate`** (Store config): checks the data after migrations and reconciliation, for example with a `Network.Check` validator. A failure ends the load as `CorruptData` on the never-overwrite path: stored data untouched, player kicked. It never sees Constella's version key.
- **`CheckWrites`** (Store config, off by default): `Set`, `Update` and `Mutate` raise at the write when a value can't be saved to a DataStore (Instances, functions, Roblox types, NaN, mixed or sparse tables, non-string keys, cycles), naming where (`Owned.Swords[2].Damage is a Vector3`), instead of failing at the next save. `CheckWrites = RunService:IsStudio()` catches mistakes while testing at no cost on live servers.
- **Types:** 13 new root types (84 in all): the contract types above, `ContractConfig<T...>`, `TypedServerEvent<T...>`, `TypedServerFunction<A..., R...>`, `TypedClientEvent<T...>`, `TypedClientFunction<A..., R...>`, `DataBackend`, `DataSession`, `DataSessionOptions`, `MutateOptions`, `MemoryAdapter` and `MemoryAdapterDatabase`. A custom Data backend can now be written against the exported types.
- **Type tests** (`tests/types/`, `.github/scripts/check_types.py`, run in CI): `pass/` must type-check, and each of the 11 files in `fail/` must produce exactly the error it declares. They caught a contract design that type-checked but inferred nothing (every contract type was silently `any`) before it shipped.
- **Lazy-loading test** (`Lazy.spec`): every module and every Network and Data part is required from a copy of the package holding only its documented dependencies, so an undeclared `require` fails the suite. It confirms that Contract loads no validators, that Replication's client side loads no Network server code, and that Data never loads Network or Debug.
- **Tests:** 84 more (387 in all), including contract endpoints through all five gates, a hostile real client calling contract endpoints in the Play-mode integration test (`tests/shared/IntegrationContract.luau`), and leak tests for contract endpoints, client events, released profiles after `Mutate` and Pool. TestKit gains `t.leaked(build)` and `t.fakePlayer()`.
- **Benchmarks:** a contract endpoint next to the plain one; writing one key of a 20-key profile with `Set`, `Update`, `Mutate` and `Mutate` with `Keys`; `Set` of a 40-item table with and without `CheckWrites`.
- `.github/scripts/studio_unit.luau`: runs the unit suite headless through Studio's RunScript (see CONTRIBUTING).

### Changed
- **Template:** the shop is a Network contract in `Shared/Net`, so its server handler and client call are type-checked against each other. The `src/` demo stays on the plain API.
- **Types:** `Logger` in `Network.Server` and `Replication.Server` options is typed as a Constella.Debug logger (it was `any`), like Data's. `Cleanup:Connect` checks the callback's parameters against the signal's. `ProfileStoreAdapter.new` returns a `DataAdapter` and `MemoryAdapter.new` a `MemoryAdapter` (both were `any`). Code that passed something else type-checked before and is now a type error; at runtime nothing changed.
- **Docs:** Architecture lists all module-level state (it omitted Signal's and Promise's runner pools, Signal's connection counter and Promise's rejection handler) and no longer says every module is one file; its dependency table now covers each Network and Data part and is enforced by `Lazy.spec`. GameLayout's "share names, not rules" became "share shapes, not rules", for contracts.

### Fixed
- **Network (client), memory leak:** `client:Event(name)` kept every event object it ever returned until `client:Destroy()`, so looking an event up repeatedly (once per respawn, say) grew without bound. A client now holds an event only while it has connections.
- **Network (client), memory leak:** an event kept every connection made through it, including ones the game had already disconnected, so connecting and disconnecting the same event repeatedly grew without bound. Disconnected connections are now dropped as new ones are made (amortized O(1) per `Connect`). `client:Destroy()` still disconnects every live connection, including those of an event that was destroyed and connected again.
- **Network:** `RateLimiter:GetTokens(key)` created a bucket for every unknown key it was asked about. It now returns the full capacity without storing anything.
- **Benchmarks and tests:** `Bench.leakCheck` built its objects on the thread that then waited for the collector, and stale slots of that thread's stack (the loop variable held the last object) still counted as references, so one object could stay alive: the Pool leak check reported 1 of 2,000 in every build, including 0.3.7. It now builds and releases on a thread that finishes, as `t.leaked` does; a new Pool unit leak test confirms Pool frees every object.

### Performance
Measured A/B against 0.3.7 in one local Studio session, 9 runs, with 95% bootstrap intervals ([Benchmarks](https://github.com/Layfate/Constella/blob/main/docs/Benchmarks.md#040-against-037)):
- **No case got slower**, and memory per object is unchanged. Every leak check frees all 2,000 objects.
- A request through a **contract endpoint** costs the same as through a plain one (1.780 against 1.804 µs).
- `profile:Mutate` writing one key of a 20-key profile takes 3.38 µs, or 1.23 µs with `Keys` (`Set`: 0.57 µs). `Set` of a 40-item table takes 28.4 µs with `CheckWrites` (1.8 µs without), so it's meant for Studio.

### Upgrade notes
- No runtime behaviour changed for existing code. The type changes above can turn code that passed a non-Debug logger, or an untyped signal callback with the wrong parameters, into a type error.
- One ModuleScript is new in the package, `Network/Contract`. If you installed the `.rbxm`, replace the whole Constella folder with the new download.

## 0.3.7 — 2026-11-17

Measurements with real clients and engine-measured traffic, a soak harness, and a smaller Signal connection. No public API changed.

### Changed
- **Signal:** connections form a circular list with the signal as its sentinel, so a connection no longer stores a reference to its signal and `Connect`/`Disconnect` don't branch on head or tail. 144 bytes per connection instead of 160, and `Connect`+`Disconnect` 7% faster [95% CI −16, −2]; `Fire` with one listener is 4% slower [+3, +6] (about 0.02 µs), and unchanged with 10 or more. Measured A/B against 0.3.6 in one Studio session, 15 runs. Ordering, snapshot `Fire`, error isolation and retention behaviour are unchanged.

### Added
- **Load and soak tests with real clients** (`tests/load/`, `load.project.json`, `.github/scripts/studio_load.ps1`): one server and N real Studio client processes connected through Roblox's network replicator. Traffic comes from the engine's own counters, not estimates. The soak runs the full game tick plus object churn for as long as you set, with a control run that does no Constella work; no multi-hour soak result is published yet. See [Benchmarks](https://github.com/Layfate/Constella/blob/main/docs/Benchmarks.md#real-clients). Measured with 1–8 real clients: a one-field change to a 40-item inventory costs 130 bytes on the wire with Delta against 1,184 for the full value (89% less; the estimate had said 95%), and with real sends Delta also takes less server time than a full send. Every replica matched the server exactly, and the server accepted and rejected exactly the requests clients sent.
- **Reproduction kit:** `.github/scripts/reproduce.ps1` runs the benchmarks, the load test and optionally a soak on your machine and writes one report; a "Benchmark result" issue template collects outside results. The comparison libraries are pinned in `.github/bench-libs.json`, shared by CI and local runs (`fetch_bench_libs.py`).
- **Benchmarks:** `RunBenchmarks({ Groups = { ... } })` runs only some groups, and the report has a behaviour check: what each signal does after user code cancels one of its idle threads.
- **Tests:** six Signal tests for the connection list (first, middle and last removed; a listener connected after the last one is removed mid-`Fire`; `DisconnectAll` inside a listener; `Once` among others; a cancelled idle runner).

## 0.3.6 — 2026-11-17

Every public type is now exported from the root module. No runtime behaviour changed.

### Added
- **Types:** the root module exports all 71 public types, so `local Constella = require(Packages.Constella)` is enough to write `Constella.Context`, `Constella.Store<PlayerData>`, `Constella.Value<number>`, `Constella.Signal<T...>` and so on. Names match each module's own, with a module prefix where two would clash (`NetworkServer`/`ReplicationServer`, `NetworkServerOptions`, `ComponentOptions`, `PoolStats`, `LogLevel`, ...). With Wally, `wally-package-types` re-exports them into the link file; before, Wally and pesde users couldn't reach these types at all, because the link file has no submodules to import them from.
- **Tests:** `Types.spec` annotates values with the root types (checked by luau-lsp in CI) and checks that requiring the root module still loads no submodule.

### Changed
- **Template and demo** use the root types (`Constella.Context`) directly. The template's `Shared/Types` module is gone.

## 0.3.5 — 2026-11-17

A starter template, a typed demo and a Game layout guide. The library code is identical to 0.3.4 apart from the version number.

### Added
- **Starter template** (`template/`): a small working game laid out across ReplicatedStorage, ServerScriptService, ServerStorage and StarterPlayerScripts, with one `Main` Script per side, typed services and controllers, a server-checked shop, per-player replication and server-only config. Type checked, formatted and linted in CI; excluded from the Wally and pesde packages.
- **Docs:** [Game layout](https://github.com/Layfate/Constella/blob/main/docs/GameLayout.md) covers where code goes, dependencies through `context:Get`, typing, and security rules.

### Changed
- **Demo:** the services and controllers in `src/server` and `src/client` use Constella's exported types (`Core.Context`, `Store<T>`, `State.Value<T>`, `Cleanup`) instead of `any`. Dependencies are typed with type-only `typeof(require(...))` imports, and the reward service connects through `Signal:Connect` so profile data is type checked. Behaviour is unchanged.

## 0.3.4 — 2026-11-16

Documentation only: the code is identical to 0.3.3.

### Fixed
- **README:** the logo and every link (docs, examples, changelog, license) use full GitHub URLs. Relative paths didn't resolve where the packaged README is shown, such as on pesde, so the logo was broken and the links went nowhere.

## 0.3.3 — 2026-11-16

Faster Replication sends through a faster payload check, plus package metadata and install docs. No behaviour or public API changed.

### Performance
Measured A/B against 0.3.2 on a Roblox server (the CI benchmark on pull request #6: 7 runs, alternating order, 95% bootstrap confidence intervals), and in the local Luau runtime (Lune, 9–11 alternating rounds).
- **Network.Payload:** the walk that checks size, depth and node limits handled every key and every plain value with a recursive call. Strings, numbers and booleans are now added inline, with the same limits checked in the same order, so sizes and rejection reasons are unchanged. A 20,000-case randomized comparison with 0.3.2 (every limit and every refusal) found no difference. On its own, in Lune, the walk is 33–45% faster.
- **Replication:** publishing one change to a 40-item inventory on a Roblox server: full value **32% faster** (95% CI −40 to −27%), `Delta = true` **28% faster** (−33 to −27%).
- **Network:** a whole request is unchanged within noise (−3%): measuring the payload is a small part of rate limiting, schema checks and authorization.

### Changed
- `wally.toml` sets `homepage` to the documentation site, so wally.run links to it.
- The README explains how to keep Constella's exported type names when installing with Wally (`wally-package-types`).

## 0.3.2 — 2026-11-14

Fixes for players who leave while a request, share or resync is in flight, `Changed` for in-place `Update` edits, and faster hot paths. No public API was removed or renamed.

### Fixed
- **Network:** a request that arrives after its player's `PlayerRemoving` is dropped (functions answer `Unavailable`). Before, it created rate-limit state keyed by the departed Player that nothing cleared, which kept the Player alive. Dropped requests aren't counted as client rejections.
- **Replication:** `ShareWith` for a player who has already left (for example after a yielding profile load) returns a share that is already stopped and keeps nothing. Before, it kept a private bucket and a subscription to the state for the rest of the server's life.
- **Replication:** a refused resync (the snapshot fetch is rate-limited) is retried up to 5 times with backoff (1, 2, 4, 8 seconds), one fetch at a time. Before, a client whose resync was refused stayed out of date until another update happened to arrive. A snapshot that arrives after the client is destroyed is ignored.
- **Data:** loading profiles one after another from the same thread (`store:LoadAsync(player):Await()` in a loop) stopped at the 81st load: it raised Roblox's "Maximum re-entrancy depth (80) exceeded calling task.defer" and that load never settled. The load worker is now spawned once the promise is registered instead of deferred. Affects the 0.3.0 and 0.3.1 packages on Wally and pesde and the refreshed v0.3.0 `Constella.rbxm`.
- **Data:** `profile:Update(key, fn)` fires `Changed` when `fn` edits a table in place and returns it, with that table as both the new and the old value. Before, nothing fired, so listeners such as UI or replication silently missed the edit. `Update` also raises if the session ended while `fn` yielded.

### Performance
Measured A/B against the previous code (local Luau runtime, 7–15 rounds, alternating order; Roblox-server numbers come from the CI benchmark on the pull request).
- **Signal and Promise:** a listener that fires another signal, or a handler that settles another promise, reuses a parked runner thread from a small bounded stack instead of creating a coroutine each time. Nested `Fire`: 25–34% faster and about 1.2 KB less garbage per nesting level (now none). 10-step promise chain: 25–32% faster, 75% less garbage. `Fire` with several listeners checks the idle runner once per call instead of once per listener: 6–9% faster.
- **State:** a `Set` outside a batch notifies directly instead of going through the pending queue, and the default equality check is inlined: `Set` 32% faster, computed update 10% faster.
- **Network:** a request no longer allocates a tracking record (each handler holds its own in-flight slot), and function results pass through as varargs instead of two `table.pack`s. Requests allocate nothing; function requests 17% faster. A 50-player stress run with forged, oversized and burst traffic gave identical accept/reject counts and a lower worst tick.
- **Replication:** a full publish validates, measures and copies the value in one walk (`Payload.copyReplicable`): 8–10% faster.
- **Data:** profile copies clone each table in one allocation and only recurse into nested tables: load + release 14–17% faster, 2.3–2.7× faster for a 500-item profile.
- **Cleanup:** functions and threads are added without a method lookup, and functions are called directly on clean: Add + Clean 25% faster.
- **Random.choose:** weight validation inlined: 23–27% faster.

## 0.3.1 — 2026-11-14

Compared with the v0.3.0 GitHub release, 0.3.1 contains everything below. The Wally and pesde 0.3.0 packages were published after these changes were made and already contain them, as does the refreshed v0.3.0 `Constella.rbxm` on GitHub. The v0.3.0 tag and its source archives don't.

### Changed
- Removed "by Zense" from the Wally and pesde package descriptions.

### Lifecycle, concurrency and Delta replication

Lifecycle correctness, server concurrency protection, Delta replication and benchmark improvements on top of v0.3.0.

#### Fixed
- **Data:** cancelling `LoadAsync()` clears the public load entry while an independent worker releases any session returned later. Shutdown includes pending loads and yielding migrations in its budget. Cancellation, player presence and session activity are checked again before migrated data is committed.
- **Component:** suspended `Start()` threads are cancelled before Stop and Cleanup on manager destruction, tag removal and ancestry removal.
- **Signal:** both Connect and Once replace an idle runner cancelled by user code.
- **Replication:** snapshots own an independent copy of the last validated value, including nested tables. Rejected updates and later edits to game-owned tables cannot corrupt that cache.
- **Pool:** failing prewarm Reset disposes the new object; constructor failure also disposes earlier prewarmed objects. Prewarming a destroyed pool raises.

#### Behavior and configuration notes
- Network namespaces now default to 16 concurrent requests per player and 256 overall, across endpoints and including yielding validation, authorization and handlers. Configure `MaxInFlightPerPlayer` and `MaxInFlight` on `Network.Server.new`. Excess function requests return `RateLimited`; server counters use `Busy`.
- Rejection logs aggregate counts per endpoint/reason over `RejectLogInterval` (default 5 seconds). `OnReject` and rejection counters still see every rejection.
- Component teardown now cancels suspended startup work. Move work that must outlive a component into a separately owned task.
- The Studio CI workflow runs two clients, actual Delta delivery, stale initial snapshots, private visibility and disconnect cleanup on an authenticated Windows runner. Enable repository variable `ROBLOX_STUDIO_CI=true` and runner labels `self-hosted`, `Windows`, `roblox-studio`.
- Existing benchmark tables describe the older recorded commit; these correctness changes have not been rebenchmarked.

#### Added
- **Replication:** `Replication.Server.new(namespace, { Delta = true })` sends a change from one table to another as a patch (only what changed, recursively) whenever that's smaller than the whole value: 90 bytes instead of 1,929 for one changed field of a 40-item inventory. The server diffs against a private copy of what clients have, so editing a table in place and then setting a copy still replicates every change. A patch that arrives early is held until the value it builds on arrives; one that can't be applied makes the client fetch a fresh snapshot. Off by default. See [Replication](docs/Replication.md#delta-updates).
- **Network:** `Payload.measureReplicable(limits, value)`, which also rejects values that can't be replicated, in the same walk.
- **Benchmarks:** LemonSignal, Janitor and evaera/roblox-lua-promise as competitors (pinned by commit and SHA-256); Zone, Replication (time and bytes), Data, Component and a 50-player server tick; 7 runs; a 95% bootstrap confidence interval for every A/B comparison. **CI now fails a pull request** when a case is more than 10% slower than its base commit with the interval above +5%.
- **Tests:** lifecycle and concurrency regressions, Delta round trips over remote-safe random tables, 300 random updates kept in sync with in-place edits, held and out-of-order patches, resync, recycled threads, and Zone re-entrancy. The automated Studio integration run checks two real clients, Delta serialization, stale initial snapshots, private visibility and disconnect cleanup.

#### Changed
- **Promise:** executors and handlers run on recycled threads, like Signal's listeners, instead of a new coroutine each; `Then`, `Finally` and `Await` queue data instead of closures; state is stored compactly. `resolve` + `Then` + `Await` is 47% faster, and a pending promise uses 56% less memory (242 bytes; evaera's uses 2,896). Handlers still run in order, each on a thread of its own, and one that yields never delays the others.
- **Replication:** a value is checked and measured in one walk instead of two: publishing is 33% faster.
- **Zone:** no table copy per step, and no protected call around the built-in position getters (they can't raise): 8–13% faster. Position callback errors are reported after the step's loop.
- **Signal:** one connection counter shared by every signal, and no per-signal count to maintain; `GetConnectionCount` now counts the list.
- **Network:** payload measurement no longer has its own protected call (the whole check already runs in one): about 6% faster per request.

## 0.3.0 — 2026-11-14

Typed public API, Data out of beta, fixes for cancelled waiting threads and for references kept longer than needed, and fewer allocations on hot paths. No modules or public functions were removed, and no behaviour changed except as listed under Fixed.

### Fixed
- **Promise, Signal, Core, Network, Data:** a waiting thread that was cancelled in the meantime (with `task.cancel`, for example by a `Cleanup`) was still resumed, which raises. Resolving a promise could then throw and skip the remaining `Await` callers. `App:Start()` could raise after `Started` had fired and leave other `AwaitStart` callers waiting forever. `Signal:Wait` reported an error, and the Network client and the ProfileStore save waiter logged one. Cancelled waiters are now skipped.
- **Data:** the store kept a reference to every player who was released while their profile was still loading (a player who left mid-load), for the life of the server.
- **Promise:** a settled promise kept the promises it was chained from, and their values, alive for as long as it was referenced, and kept its cancel hooks too. Both are released when it settles. A cancel hook registered after the promise settled is no longer stored (it could never run).
- **Signal:** a `Connection` kept after `Disconnect` (for example in a field) kept its listener, and everything the listener captured, alive. It now lets go of the listener. After `DisconnectAll` or `Destroy`, kept connections no longer keep the signal alive either.
- **Packaging:** the Wally package would have contained the whole repository, including build output and a downloaded copy of ProfileStore, because Wally 0.3.2 ignores `include`. `wally.toml` now excludes everything but the library, and pesde no longer ships a hand-written `default.project.json` (pesde generates it on install).

### Changed
- **Performance:** fewer allocations on hot paths, with identical results. Measured A/B on a Roblox server ([Benchmarks](docs/Benchmarks.md)): `Random.choose` 4.3× faster, `State` `Set` about 20% faster, each Network request about 15% faster, and a resolved promise 32% smaller. Everything else is unchanged within noise.
  - `Random.choose` and `Random.chooseIndex` no longer build an error label for every entry on every call, and allocate nothing without modifiers. They pick exactly the entry `lootTable:Roll` picks for the same roll (a new test checks 3,000 rolls).
  - `Promise` creates its internal lists only when needed, instead of three tables per promise.
  - `State` `Set` allocates nothing (internal buffers are reused). Computed states with 1–3 sources no longer build an array on every recompute.
  - `Cleanup` no longer creates a closure for every table resource it adds, `Network` no longer creates one to measure every request's payload, `Replication` builds its size limits once instead of on every update, and `Zone` no longer allocates on steps where nothing entered or left.
- **Types:** the public API is properly typed.
  - `Promise<T>` is generic in its value type; `Promise.resolve`, `Promise.delay`, `:Finally`, `:Timeout` and `:Expect` keep the type. `:Then`/`:Catch` return the new `AnyPromise` type.
  - `Data.Store.new` takes `T` from `Template`: `Store<T>`, `Profile<T>` with a typed `Data`, and `LoadAsync` returns `Promise<Profile<T>>`.
  - `Config.Adapter` is the new `Data` `Adapter` type and `Config.Logger` is a Debug logger, instead of `any`.
  - Every exported class type gives its methods a real `self` type (122 signatures) instead of `self: any`.
  - Existing annotations keep working: `Promise`, `Store` and `Profile` without type arguments mean the old untyped versions.
- **Data is no longer beta.** Everything that can be checked before a live game has now been verified on real DataStores on real Roblox servers (see [docs/Data.md](docs/Data.md#status-and-verification)). The API is unchanged.
- **Tests:** the Network integration test counts accepted and rejected requests per player, so it also passes with several clients (Studio Server & Clients mode), where each player has its own rate limit.

### Added
- **Tests:** a regression test for each fix above. TestKit gains `t.collected(weakTable)`, which waits for the garbage collector to free objects.
- **Benchmarks:** Promise and computed-State cases, memory per promise, and leak checks for kept connections and kept promise chains. The suite can measure several builds of the package in one session, alternating case by case. On pull requests, CI runs it on a Roblox server against the base commit and adds the report to the job summary.
- **Packaging:** every push builds the Wally and pesde packages and checks that each contains exactly the library. Releases publish to both registries when their tokens are set, and fail if `init.luau`, `wally.toml` and `pesde.toml` disagree with the tag.
- **Docs site:** https://layfate.github.io/Constella/ (GitHub Pages from `docs/`).
- **CI:** two live Data scenarios run on real Roblox servers on every push ([`tests/server/Live.luau`](tests/server/Live.luau)). A player moves to a second server: server B sees server A's data, A gives up the session and kicks the player, and B's save is the one stored. And 15 sessions load and save at once on one server.
- **Docs:** [Data](docs/Data.md) explains ProfileStore's MessagingService subscription limit for servers that keep many profiles open with few players.
- **CI:** the whole test suite runs on a real Roblox server on every push, through Open Cloud: the CI place is built from `ci.project.json` with a pinned ProfileStore, published to a dedicated CI experience, and run with the Luau execution API, including the live DataStore tests.

### Verified
- **Multiplayer:** in Studio Server & Clients mode with 5 players, Network passed for every player, Replication passed on every client, and Data on real DataStores saved every value when two players left at once and when one left during shutdown.
- **Data:** the live DataStore tests pass on real DataStores through ProfileStore 1.0.3, in Studio Play mode and on a Roblox server in CI, and so do players moving between live servers (see the CI entry above).

## 0.2.0 — 2026-11-14

Verification and performance release: fixes from two code reviews (each with a regression test), Data verified against real ProfileStore, a faster Signal, a benchmark suite, and CI. No modules or public functions were removed.

### Upgrading from 0.1.0
- **Data:** with ProfileStore, `profile:Save()`, `store:Release()` and `store:Shutdown()` now yield until ProfileStore has finished writing, for up to `SaveTimeout` (30 seconds by default). Code that called them expecting an immediate return now waits for the real save.
- **Network:** a client function allows at most 8 outstanding `Invoke` calls by default. Further calls fail fast with `"TooManyRequests"` instead of piling up threads. Raise `MaxInFlight` if you need more.
- **Core:** a `Start` that is still running when its definition stops (for example a `while true do ... task.wait() end` loop) is now cancelled just before that definition's `Stop`, on `app:Stop()` and on a failed startup. Move work that must outlive `Stop` out of `Start`.

### Fixed
- **Data:** `store:Shutdown()` only waited for the sessions it released itself. A release that was already saving (a player who left just before the server closed) wasn't counted, so `Shutdown` could return `true` before that final save finished. It now waits for every session that is still ending.
- **Core:** a `Start` that yielded and never returned kept running after `app:Stop()` and after a failed startup had rolled back. It's now cancelled before its definition's `Stop`.
- **Replication:** a share that was stopped and recreated under the same name restarted its version at 1, so clients could discard its updates as stale. Versions now come from one counter per replicator that only ever increases.
- **Replication:** snapshots read the live state, so a value rejected as an update (unsupported or oversized) could still be served by a later snapshot. Shares now cache the last value that passed validation, and the initial value gets the full size check at `Share` time.
- **Network:** an error inside a Schema validator (for example a `Check.refine` predicate) wasn't caught. For a RemoteFunction, that could send the server's error text to the client. Validation and payload measurement now run in protected calls: errors go to `OnError` and the request is rejected as `InvalidArguments`. Both entry points also guard the whole check sequence.
- **Data:** with ProfileStore, `profile:Save()`, `store:Release()` and `store:Shutdown()` returned before anything was written, because ProfileStore saves on a separate thread and fires `OnSessionEnd` before its final write. The adapter now waits for ProfileStore's `OnAfterSave`, capped by a new `SaveTimeout` option (30 seconds by default).

### Changed
- **Signal:** listener threads are recycled and connections live in a linked list, instead of creating a new coroutine per listener and copying the list on every `Fire`. `Fire` is 3–4× faster; ordering, snapshot and error-isolation behaviour are unchanged.
- **Cleanup:** plain resources are stored in two parallel arrays instead of a table each, using about 4× less memory.
- **Signal:** `Fire` dispatches listeners inline instead of through a helper call, so it is about 3–5% faster. Memory per connection (160 bytes), ordering, snapshot and error-isolation behaviour are unchanged.
- **Tests:** the Signal memory tests no longer depend on which tests ran before them, and still fail against deliberately leaking Signals.

### Added
- **Data:** `ProfileStoreAdapter.new(ProfileStore, { Mock = true })` uses ProfileStore's in-memory mock store, so tests never touch real data.
- **Tests:** `tests/server/ProfileStore.spec.luau` runs Data against real ProfileStore (verified with 1.0.3) when it's installed, and is skipped otherwise. TestKit gains `t.skip`.
- **Benchmarks:** `benchmarks/` suite and [docs/Benchmarks.md](docs/Benchmarks.md), comparing with sleitnick/signal, sleitnick/trove and plain Roblox approaches.
- **Network:** `MaxInFlight` on client functions (default 8) bounds outstanding `InvokeServer` calls, counting timed-out ones that haven't returned. Beyond it, `Invoke` fails fast with `"TooManyRequests"`. Also adds `fn:GetInFlight()`.
- **Core:** `WaitForStart` and `StartTimeout` let critical services act as a readiness gate. `App:Start` waits for their `Start` to finish, and any error or timeout fails startup with a rollback.
- **CI:** a GitHub Actions workflow checks formatting (StyLua), lint (selene) and Roblox types (luau-lsp, strict) on every push and pull request.
- **Benchmarks:** the report also lists every run's result, not just the median, best and worst. New cases: Signal `Fire` with 100 and 1,000 listeners, and hand-written weighted-pick baselines without validation for Random.
- **Docs:** a server-authoritative reward pattern in [docs/Random.md](docs/Random.md#server-authoritative-rewards).
- **Releases:** publishing a GitHub release builds `Constella.rbxm` from the tagged source with the pinned Rojo and attaches it. The build fails if the tag doesn't match `Constella.Version`.
- **Repository:** [SECURITY.md](SECURITY.md) with private vulnerability reporting, issue and pull request templates, and Dependabot for the workflow actions.

## 0.1.0 — 2026-11-13

First release, made by Zense. Every module listed in the roadmap is included. `Data` is marked beta.

### Core architecture
- `Constella` root module: lazy loading (requiring one module never loads the others) and a read-only public table.
- `Core` / `App`:
  - explicit apps with dependency-ordered Init/Start/Stop;
  - checks for duplicates, missing dependencies, cycles (with the cycle path) and the wrong environment (client/server);
  - rollback when startup fails;
  - dependency injection limited to the dependencies a definition declares.

### Utilities
- `Signal`: Connect/Once/Wait/Fire/DisconnectAll/Destroy, with snapshot dispatch and error isolation.
- `Cleanup`: Add/Set/Get/Remove/Detach/Connect/Extend/AttachToInstance/Clean/Destroy. Idempotent and LIFO, keeps cleaning when one disposal fails, and cancels Promises.
- `State`:
  - values, `computed`/`select`, `batch`, `Observe`, custom equality;
  - glitch-free updates (no in-between notifications), so a value with several sources notifies once per change;
  - `State.bind` for UI bindings.
- `Random`: `choose`, `chooseIndex`, `lootTable`, `chance`, `shuffle`, plus `Luck` and `Multipliers` modifiers with documented math. Supports seeded RNGs.
- `Promise`:
  - chaining, adopting returned promises, and cancellation (downstream, and upstream once a promise has no other consumers);
  - `all`, `allSettled`, `race`, `delay`, `retry` with backoff, `fromEvent` and `Timeout`;
  - typed `PromiseError`s and reporting of unhandled rejections.
- `Debug`: structured loggers with levels, lazy messages and sinks; metrics with counters, observations and timers.

### Game systems
- `Network`:
  - only the server creates remotes, each inside a namespace it owns;
  - schema validation (`Network.Check`), per-player rate limits, and caps on payload size, depth and value count;
  - `Authorize` hooks;
  - clients get generic error codes, and client calls time out instead of hanging;
  - rejections are visible on the server through `OnReject`, `GetStats` and the logger;
  - the server never invokes clients.
- `Replication`: explicit server→client State replication, with public and per-player shares, versioned updates, value checks and read-only client copies.
- `Component`: CollectionService tag components with ancestry safety, `Filter`, Start/Stop, a Cleanup per object, and Added/Removed signals.
- `Pool`: bounded pools (`MaxIdle`/`MaxActive`), Reset/OnAcquire hooks, deterministic release and `Pool.instances`.
- `Zone`: box, sphere and moving-part zones; Entered/Exited; tracking of players, parts and models; `ExitPadding` hysteresis; manual or Heartbeat updates.
- `Data` (beta, server only):
  - `Store` with versioned migrations run on a copy, template reconciliation and load retries;
  - when a load fails, the player is kicked and stored data is never overwritten;
  - handling for lost sessions, `BindPlayers`, a shutdown time budget, and stats;
  - `ProfileStoreAdapter` for production, and `MemoryAdapter` for tests (session locking, several servers and failure injection).

### Tooling
- A Studio test suite (unit tests, Data failure simulations) plus Play-mode Network and Replication integration tests.
- A demo place (persisted and replicated coins, a networked shop) and one example per module.
- Rojo, Wally and pesde configuration.
