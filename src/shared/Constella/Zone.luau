--!strict
--[=[
	Constella.Zone

	Enter/exit detection for players, parts, models or anything with a
	position, inside a box or sphere.

	How it works
	- Tracked items are point-tested against the zone every `Interval`
	  seconds (default 0.1) on Heartbeat, or whenever you call `Step()`.
	- A quick bounding-sphere distance check rejects far-away items before
	  the exact box test, so idle zones cost very little.
	- `ExitPadding` adds hysteresis: an item inside only exits once it is
	  more than ExitPadding studs outside, which stops flickering at edges.
	- Events fire after every item has been evaluated, in tracking order,
	  so handlers may freely Track/Untrack.
	- A zone made from a BasePart follows the part as it moves, and is
	  destroyed when the part is destroyed. Ball-shaped Parts are spheres;
	  every other part is treated as its bounding box.
	- Many zones can share one `Zone.Scheduler`: one Heartbeat connection,
	  one position read per item per frame, and an optional time budget.

	Item positions
	- Player   -> character HumanoidRootPart (outside when there is none)
	- BasePart -> Position;  Model -> GetPivot();  Attachment -> WorldPosition
	- anything else -> pass `getPosition` to Track
]=]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Signal = require(script.Parent.Signal)
local Cleanup = require(script.Parent.Cleanup)

export type BoxShape = { CFrame: CFrame, Size: Vector3 }
export type SphereShape = { Position: Vector3, Radius: number }
export type Shape = BasePart | BoxShape | SphereShape

-- Type only: `typeof` in a type annotation isn't evaluated at runtime, so
-- Zone still doesn't load Debug unless you pass it a Metrics object.
type Metrics = typeof(require(script.Parent.Debug).Metrics.new())

export type SchedulerOptions = {
	--- Milliseconds per frame the scheduler may spend on its zones, event
	--- handlers included. Zones that don't fit wait for the next frame, the
	--- longest-waiting first. At least one zone runs per frame. Defaults to
	--- no limit.
	Budget: number?,
	--- Set false to only update when you call Step(). Defaults to true.
	AutoUpdate: boolean?,
	--- A Constella.Debug metrics object that receives Zone.* measurements.
	Metrics: Metrics?,
}

export type SchedulerStats = {
	--- Zones on this scheduler now.
	Zones: number,
	--- Frames in which at least one zone was updated.
	Frames: number,
	--- Zone updates.
	Steps: number,
	--- Times a due zone had to wait for the next frame (over budget).
	Deferred: number,
	--- Position reads saved because another zone had just read the item.
	CacheHits: number,
	--- Time spent updating zones, event handlers included.
	TotalMs: number,
	MaxFrameMs: number,
}

export type Scheduler = {
	--- Advances the clock by `deltaTime` seconds and updates the due zones.
	--- Called on every Heartbeat unless AutoUpdate is false.
	Step: (self: Scheduler, deltaTime: number) -> (),
	GetStats: (self: Scheduler) -> SchedulerStats,
	--- Stops updating its zones. The zones themselves stay usable.
	Destroy: (self: Scheduler) -> (),
}

export type Options = {
	--- Seconds between automatic updates. Defaults to 0.1.
	Interval: number?,
	--- Extra distance (studs) an item must travel past the edge to exit.
	ExitPadding: number?,
	--- Set false to only update when you call Step(). Defaults to true.
	AutoUpdate: boolean?,
	--- Updates this zone from a shared scheduler instead of its own Heartbeat
	--- connection.
	Scheduler: Scheduler?,
	--- Receives errors from position callbacks. Defaults to re-raising on a new thread.
	OnError: ((message: string) -> ())?,
}

--- `T` is what the zone tracks: `local zone: Zone<Player> = Zone.new(part)`.
export type Zone<T = any> = {
	Entered: Signal.Signal<T>,
	Exited: Signal.Signal<T>,
	Track: (self: Zone<T>, item: T, getPosition: (() -> Vector3?)?) -> (),
	Untrack: (self: Zone<T>, item: T) -> (),
	TrackPlayers: (self: Zone<T>) -> (),
	Contains: (self: Zone<T>, position: Vector3, padding: number?) -> boolean,
	IsInside: (self: Zone<T>, item: T) -> boolean,
	GetInside: (self: Zone<T>) -> { T },
	Step: (self: Zone<T>) -> (),
	Destroy: (self: Zone<T>) -> (),
}

local PREFIX = "[Constella.Zone] "
local DEFAULT_INTERVAL = 0.1

local function isFiniteNonNegative(value: any): boolean
	return type(value) == "number" and value == value and value >= 0 and value ~= math.huge
end

local function defaultPositionGetter(item: any): (() -> Vector3?)?
	if typeof(item) ~= "Instance" then
		return nil
	end
	if item:IsA("Player") then
		return function()
			local character = item.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			return if root and root:IsA("BasePart") then root.Position else nil
		end
	elseif item:IsA("BasePart") then
		return function()
			return item.Position
		end
	elseif item:IsA("Model") then
		return function()
			return item:GetPivot().Position
		end
	elseif item:IsA("Attachment") then
		return function()
			return item.WorldPosition
		end
	end
	return nil
end

-- Returns a function that reads the current geometry:
--   ("box", cframe, halfSize) or ("sphere", center, radius)
local function resolveShape(shape: any, level: number): () -> (string, any, any)
	if typeof(shape) == "Instance" then
		if not shape:IsA("BasePart") then
			error(PREFIX .. ("Zone shape must be a BasePart, box or sphere, got %s"):format(shape.ClassName), level)
		end
		local isBall = shape:IsA("Part") and (shape :: Part).Shape == Enum.PartType.Ball
		return function()
			if isBall then
				local size = shape.Size
				return "sphere", shape.Position, math.min(size.X, size.Y, size.Z) / 2
			end
			return "box", shape.CFrame, shape.Size / 2
		end
	end
	if type(shape) == "table" then
		if typeof(shape.CFrame) == "CFrame" and typeof(shape.Size) == "Vector3" then
			local cframe, half = shape.CFrame, shape.Size / 2
			return function()
				return "box", cframe, half
			end
		end
		if typeof(shape.Position) == "Vector3" and isFiniteNonNegative(shape.Radius) then
			local center, radius = shape.Position, shape.Radius
			return function()
				return "sphere", center, radius
			end
		end
	end
	error(PREFIX .. "Zone shape must be a BasePart, { CFrame, Size } or { Position, Radius }", level)
end

local function contains(kind: string, a: any, b: any, position: Vector3, padding: number): boolean
	if kind == "sphere" then
		return (position - a).Magnitude <= b + padding
	end
	local cframe: CFrame, half: Vector3 = a, b
	-- Cheap rejection: outside the box's bounding sphere.
	local reach = half.Magnitude + padding * 1.7320508
	if (position - cframe.Position).Magnitude > reach then
		return false
	end
	local localPosition = cframe:PointToObjectSpace(position)
	return math.abs(localPosition.X) <= half.X + padding
		and math.abs(localPosition.Y) <= half.Y + padding
		and math.abs(localPosition.Z) <= half.Z + padding
end

-- Removes the empty slots Untrack leaves in the tracking order.
local function compact(self: any)
	local order = self._order
	local count, kept = #order, 0
	for index = 1, count do
		local entry = order[index]
		if entry then
			kept += 1
			if kept ~= index then
				order[kept] = entry
				entry.index = kept
			end
		end
	end
	for index = count, kept + 1, -1 do
		order[index] = nil
	end
	self._holes = 0
end

local ZoneClass = {}
ZoneClass.__index = ZoneClass

function ZoneClass.Contains(self: any, position: Vector3, padding: number?): boolean
	if typeof(position) ~= "Vector3" then
		error(PREFIX .. ("Contains expects a Vector3, got %s"):format(typeof(position)), 2)
	end
	local kind, a, b = self._geometry()
	return contains(kind, a, b, position, padding or 0)
end

function ZoneClass.Track(self: any, item: any, getPosition: (() -> Vector3?)?)
	if self._destroyed then
		error(PREFIX .. "Cannot track items on a destroyed Zone", 2)
	end
	if item == nil then
		error(PREFIX .. "Cannot track nil", 2)
	end
	if self._entries[item] then
		return
	end
	local getter = getPosition
	-- The built-in getters only read properties, so they can't raise and
	-- are called without a protected call.
	local trusted = false
	if getter == nil then
		getter = defaultPositionGetter(item)
		trusted = getter ~= nil
	end
	if type(getter) ~= "function" then
		error(PREFIX .. ("Cannot get a position from %s; pass getPosition"):format(typeof(item)), 2)
	end
	local order = self._order
	local index = #order + 1
	local entry: any = { item = item, getPosition = getter, trusted = trusted, inside = false, index = index }
	self._entries[item] = entry
	order[index] = entry
	if typeof(item) == "Instance" and not item:IsA("Player") then
		entry.connection = item.Destroying:Connect(function()
			self:Untrack(item)
		end)
	end
end

function ZoneClass.Untrack(self: any, item: any)
	local entry = self._entries[item]
	if entry == nil then
		return
	end
	self._entries[item] = nil
	-- Leave an empty slot instead of shifting everything after it. The next
	-- step compacts; so does this, once most slots are empty, for zones that
	-- are never stepped. Either way Untrack is O(1) amortized.
	self._order[entry.index] = false
	self._holes += 1
	if self._holes > 16 and self._holes * 2 > #self._order then
		compact(self)
	end
	if entry.connection then
		entry.connection:Disconnect()
	end
	if entry.inside and not self._destroyed then
		entry.inside = false
		self.Exited:Fire(item)
	end
end

--- Tracks every current and future player until they leave.
function ZoneClass.TrackPlayers(self: any)
	if self._trackingPlayers then
		return
	end
	self._trackingPlayers = true
	for _, player in Players:GetPlayers() do
		self:Track(player)
	end
	self._cleanup:Connect(Players.PlayerAdded, function(player: Player)
		self:Track(player)
	end)
	self._cleanup:Connect(Players.PlayerRemoving, function(player: Player)
		self:Untrack(player)
	end)
end

function ZoneClass.IsInside(self: any, item: any): boolean
	local entry = self._entries[item]
	return entry ~= nil and entry.inside
end

function ZoneClass.GetInside(self: any): { any }
	local inside = {}
	for _, entry in self._order do
		if entry and entry.inside then
			table.insert(inside, entry.item)
		end
	end
	return inside
end

-- Evaluates every tracked item and fires Entered/Exited. `positions`, when a
-- scheduler passes it, holds the positions already read this frame (false
-- for "no position"). Returns how many reads it saved.
local function step(self: any, positions: { [any]: any }?): number
	if self._destroyed then
		return 0
	end
	if self._holes > 0 then
		compact(self)
	end
	local hits = 0
	local kind, a, b = self._geometry()
	local padding = self._exitPadding
	-- Created on the first change (or failure) only: most steps have none.
	local changes: { any }? = nil
	local failures: { string }? = nil
	-- Iterate over a copy, because position callbacks are user code and may
	-- Track or Untrack. The copy goes into a buffer the zone reuses, unless
	-- a callback starts another Step of this zone while this one runs.
	local source = self._order
	local count = #source
	local reentered = self._stepping
	local order: { any } = if reentered then table.clone(source) else self._scratch
	if not reentered then
		table.move(source, 1, count, 1, order)
		self._stepping = true
	end
	for index = 1, count do
		local entry = order[index]
		local position
		if entry.trusted then
			if positions == nil then
				position = entry.getPosition()
			else
				local item = entry.item
				position = positions[item]
				if position == nil then
					position = entry.getPosition()
					positions[item] = position or false
				else
					hits += 1
				end
			end
		else
			local ok, result = pcall(entry.getPosition)
			if ok then
				position = result
			else
				-- Reported after the loop, so OnError (user code) can't
				-- interrupt it and leave the buffer filled.
				failures = failures or {}
				table.insert(
					failures :: { string },
					PREFIX .. ("Position callback failed for %s: %s"):format(tostring(entry.item), tostring(result))
				)
			end
		end
		local inside = false
		if typeof(position) == "Vector3" then
			inside = contains(kind, a, b, position, if entry.inside then padding else 0)
		end
		if inside ~= entry.inside then
			entry.inside = inside
			if changes then
				table.insert(changes, entry)
			else
				changes = { entry }
			end
		end
	end
	if not reentered then
		-- Don't keep untracked items alive through the buffer.
		table.clear(order)
		self._stepping = false
	end
	if positions and (failures or changes) then
		-- Handlers are about to run and may move things (teleport a player,
		-- say), so the next zone must read positions again.
		table.clear(positions)
	end
	if failures then
		for _, message in failures do
			self._onError(message)
		end
	end
	if changes == nil then
		return hits
	end
	for _, entry in changes do
		-- Skip items untracked by an earlier handler in this same step.
		if self._entries[entry.item] == entry and entry.inside then
			self.Entered:Fire(entry.item)
		elseif self._entries[entry.item] == entry then
			self.Exited:Fire(entry.item)
		end
	end
	return hits
end

--- Evaluates every tracked item now and fires Entered/Exited.
function ZoneClass.Step(self: any)
	step(self, nil)
end

--- Stops updates and disconnects everything. Exited is NOT fired for items
--- that were inside.
function ZoneClass.Destroy(self: any)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._cleanup:Destroy()
	for _, entry in self._entries do
		if entry.connection then
			entry.connection:Disconnect()
		end
	end
	table.clear(self._entries)
	table.clear(self._order)
	self._holes = 0
	self.Entered:Destroy()
	self.Exited:Destroy()
end

-- Scheduler ------------------------------------------------------------------

local SchedulerClass = {}
SchedulerClass.__index = SchedulerClass

-- Records: { zone, interval, due, queued, active }. `_records` holds them in
-- the order the zones were created; `_queue` holds the due ones, first come
-- first served, so zones left over from one frame run first in the next.
-- All state lives on the scheduler and is read again after every zone: a
-- handler may create or destroy zones, and a position callback that yields
-- lets the next frame start before this one has finished.
function SchedulerClass._add(self: any, zone: any, interval: number): any
	local record = { zone = zone, interval = interval, due = self._clock + interval, queued = false, active = true }
	table.insert(self._records, record)
	return record
end

function SchedulerClass._remove(self: any, record: any)
	if not record.active then
		return
	end
	record.active = false
	record.zone = nil
	local index = table.find(self._records, record)
	if index then
		table.remove(self._records, index)
	end
end

function SchedulerClass.Step(self: any, deltaTime: number)
	if self._destroyed then
		return
	end
	if not isFiniteNonNegative(deltaTime) then
		error(PREFIX .. "Scheduler:Step expects the seconds since the last step", 2)
	end
	self._clock += deltaTime
	local queue = self._queue
	for _, record in self._records do
		if not record.queued and self._clock >= record.due then
			record.queued = true
			table.insert(queue, record)
		end
	end
	if self._head > #queue then
		return
	end

	local positions, stats, budget = self._positions, self._stats, self._budget
	local started = os.clock()
	local elapsed = 0
	local steps, hits = 0, 0
	-- Left over if a callback of the previous frame yielded.
	table.clear(positions)
	while self._head <= #queue do
		local record = queue[self._head]
		queue[self._head] = false
		self._head += 1
		if record.active then
			record.queued = false
			-- Keep the zone's rhythm instead of restarting the interval now,
			-- which would make every period up to a frame too long. Updates
			-- missed by more than an interval are dropped, not run in a burst.
			local interval = record.interval
			if interval > 0 then
				record.due += interval * (math.floor((self._clock - record.due) / interval) + 1)
			end
			steps += 1
			-- One zone's failing OnError must not stop the others.
			local ok, result = pcall(step, record.zone, positions)
			if ok then
				hits += result
			else
				task.spawn(error, result, 0)
			end
			elapsed = (os.clock() - started) * 1000
			if budget and elapsed >= budget then
				break
			end
		end
	end
	-- Hold no references between frames.
	table.clear(positions)

	-- Destroyed zones don't count as waiting.
	local waiting = 0
	for index = self._head, #queue do
		if queue[index].active then
			waiting += 1
			queue[waiting] = queue[index]
		end
	end
	for index = #queue, waiting + 1, -1 do
		queue[index] = nil
	end
	self._head = 1

	if steps == 0 then
		return
	end
	stats.Frames += 1
	stats.Steps += steps
	stats.Deferred += waiting
	stats.CacheHits += hits
	stats.TotalMs += elapsed
	stats.MaxFrameMs = math.max(stats.MaxFrameMs, elapsed)
	local metrics = self._metrics
	if metrics then
		metrics:Observe("Zone.FrameMs", elapsed)
		metrics:Increment("Zone.Steps", steps)
		metrics:Increment("Zone.Deferred", waiting)
		metrics:Increment("Zone.CacheHits", hits)
	end
end

function SchedulerClass.GetStats(self: any): SchedulerStats
	local stats = table.clone(self._stats)
	stats.Zones = #self._records
	return stats
end

function SchedulerClass.Destroy(self: any)
	if self._destroyed then
		return
	end
	self._destroyed = true
	if self._connection then
		self._connection:Disconnect()
	end
	for _, record in self._records do
		record.active = false
		record.zone = nil
	end
	table.clear(self._records)
	table.clear(self._queue)
	table.clear(self._positions)
	self._head = 1
end

local Scheduler = {}

function Scheduler.is(value: any): boolean
	return type(value) == "table" and getmetatable(value) == SchedulerClass
end

--- Creates a scheduler that updates every zone given `Scheduler = ...`.
function Scheduler.new(options: SchedulerOptions?): Scheduler
	local opts: SchedulerOptions = options or {}
	if type(opts) ~= "table" then
		error(PREFIX .. "Scheduler options must be a table", 2)
	end
	local budget = opts.Budget
	if budget ~= nil and (not isFiniteNonNegative(budget) or budget == 0) then
		error(PREFIX .. "Budget must be a positive number of milliseconds", 2)
	end
	local self: any = setmetatable({
		_clock = 0,
		_records = {},
		_queue = {},
		_head = 1,
		_positions = {},
		_budget = budget,
		_metrics = opts.Metrics,
		_stats = { Zones = 0, Frames = 0, Steps = 0, Deferred = 0, CacheHits = 0, TotalMs = 0, MaxFrameMs = 0 },
		_destroyed = false,
	}, SchedulerClass)
	if opts.AutoUpdate ~= false then
		self._connection = RunService.Heartbeat:Connect(function(deltaTime: number)
			self:Step(deltaTime)
		end)
	end
	return (self :: any) :: Scheduler
end

local Zone = {
	Scheduler = table.freeze(Scheduler),
}

function Zone.new(shape: Shape, options: Options?): Zone<any>
	local geometry = resolveShape(shape, 3)
	local opts: Options = options or {}
	if type(opts) ~= "table" then
		error(PREFIX .. "Options must be a table", 2)
	end
	local interval = opts.Interval or DEFAULT_INTERVAL
	if not isFiniteNonNegative(interval) then
		error(PREFIX .. "Interval must be a non-negative number of seconds", 2)
	end
	local exitPadding = opts.ExitPadding or 0
	if not isFiniteNonNegative(exitPadding) then
		error(PREFIX .. "ExitPadding must be a non-negative number of studs", 2)
	end
	if opts.OnError ~= nil and type(opts.OnError) ~= "function" then
		error(PREFIX .. "OnError must be a function", 2)
	end
	local scheduler: any = opts.Scheduler
	if scheduler ~= nil then
		if not Scheduler.is(scheduler) then
			error(PREFIX .. "Scheduler must be a Zone.Scheduler", 2)
		end
		if scheduler._destroyed then
			error(PREFIX .. "This Scheduler has been destroyed", 2)
		end
		if opts.AutoUpdate == false then
			error(PREFIX .. "Scheduler can't be combined with AutoUpdate = false", 2)
		end
	end

	local self = setmetatable({
		Entered = Signal.new(),
		Exited = Signal.new(),
		_geometry = geometry,
		_exitPadding = exitPadding,
		_entries = {},
		-- Entries in tracking order; false where one was untracked.
		_order = {},
		_holes = 0,
		_cleanup = Cleanup.new(),
		_scratch = {},
		_stepping = false,
		_destroyed = false,
		_trackingPlayers = false,
		_onError = opts.OnError or function(message: string)
			task.spawn(error, message, 0)
		end,
	}, ZoneClass)

	if typeof(shape) == "Instance" then
		self._cleanup:Connect((shape :: Instance).Destroying, function()
			self:Destroy()
		end)
	end

	if scheduler then
		local record = scheduler:_add(self, interval)
		self._cleanup:Add(function()
			scheduler:_remove(record)
		end)
	elseif opts.AutoUpdate ~= false then
		local elapsed = 0
		self._cleanup:Connect(RunService.Heartbeat, function(deltaTime: number)
			elapsed += deltaTime
			if elapsed >= interval then
				-- Carry the remainder over, or every period would be up to a
				-- frame too long. Whole missed intervals are dropped.
				elapsed = if interval > 0 then elapsed % interval else 0
				self:Step()
			end
		end)
	end

	return (self :: any) :: Zone<any>
end

return table.freeze(Zone)
