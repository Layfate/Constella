--!nonstrict
return function(t, Constella)
	local Zone = Constella.Zone
	local expect = t.expect

	-- A movable point that Zone can track.
	local function point(position)
		local item = { Position = position }
		return item, function()
			return item.Position
		end
	end

	local function box(size)
		return Zone.new({ CFrame = CFrame.new(), Size = size or Vector3.new(10, 10, 10) }, { AutoUpdate = false })
	end

	t.describe("geometry", function()
		t.it("tests points against a rotated box", function()
			local zone = Zone.new({
				CFrame = CFrame.new(0, 0, 0) * CFrame.Angles(0, math.rad(45), 0),
				Size = Vector3.new(10, 2, 2),
			}, { AutoUpdate = false })
			-- Along the rotated long axis: inside. Along world X: outside.
			local axis = (CFrame.Angles(0, math.rad(45), 0)).RightVector
			expect(zone:Contains(axis * 4)).toBe(true)
			expect(zone:Contains(Vector3.new(4, 0, 0))).toBe(false)
			zone:Destroy()
		end)

		t.it("tests points against a sphere", function()
			local zone = Zone.new({ Position = Vector3.new(0, 0, 0), Radius = 5 }, { AutoUpdate = false })
			expect(zone:Contains(Vector3.new(0, 4.9, 0))).toBe(true)
			expect(zone:Contains(Vector3.new(0, 5.1, 0))).toBe(false)
			expect(zone:Contains(Vector3.new(0, 5.1, 0), 1)).toBe(true)
			zone:Destroy()
		end)

		t.it("rejects invalid shapes and options", function()
			expect(function()
				Zone.new({})
			end).toThrow("Zone shape must be")
			expect(function()
				Zone.new(Instance.new("Folder"))
			end).toThrow("Zone shape must be a BasePart")
			expect(function()
				Zone.new({ Position = Vector3.zero, Radius = 1 }, { ExitPadding = -1 })
			end).toThrow("ExitPadding")
		end)
	end)

	local function enterAndExit(scheduled: boolean)
		local schedulers = {}
		local function newZone(shape, options)
			if scheduled then
				options.AutoUpdate = nil
				options.Interval = 0
				options.Scheduler = Zone.Scheduler.new({ AutoUpdate = false })
			end
			local zone = Zone.new(shape, options)
			schedulers[zone] = options.Scheduler
			return zone
		end
		local function newBox()
			return newZone({ CFrame = CFrame.new(), Size = Vector3.new(10, 10, 10) }, { AutoUpdate = false })
		end
		local function step(zone)
			if scheduled then
				schedulers[zone]:Step(1 / 60)
			else
				zone:Step()
			end
		end

		t.it("fires Entered and Exited once per transition", function()
			local zone = newBox()
			local item, getPosition = point(Vector3.new(100, 0, 0))
			local log = {}
			zone.Entered:Connect(function(entered)
				table.insert(log, { "enter", entered })
			end)
			zone.Exited:Connect(function(exited)
				table.insert(log, { "exit", exited })
			end)
			zone:Track(item, getPosition)
			step(zone)
			item.Position = Vector3.new(1, 0, 0)
			step(zone)
			step(zone)
			expect(zone:IsInside(item)).toBe(true)
			expect(zone:GetInside()).toEqual({ item })
			item.Position = Vector3.new(100, 0, 0)
			step(zone)
			expect(log).toEqual({ { "enter", item }, { "exit", item } })
			zone:Destroy()
		end)

		t.it("ExitPadding keeps items inside until they move past the padding", function()
			local zone = newZone({ CFrame = CFrame.new(), Size = Vector3.new(10, 10, 10) }, {
				AutoUpdate = false,
				ExitPadding = 2,
			})
			local item, getPosition = point(Vector3.new(4, 0, 0))
			zone:Track(item, getPosition)
			step(zone)
			expect(zone:IsInside(item)).toBe(true)
			item.Position = Vector3.new(6, 0, 0) -- outside the box, inside the padding
			step(zone)
			expect(zone:IsInside(item)).toBe(true)
			item.Position = Vector3.new(7.5, 0, 0)
			step(zone)
			expect(zone:IsInside(item)).toBe(false)
			-- Re-entering uses the real boundary, not the padded one.
			item.Position = Vector3.new(6, 0, 0)
			step(zone)
			expect(zone:IsInside(item)).toBe(false)
			zone:Destroy()
		end)

		t.it("treats a missing position as outside", function()
			local zone = newBox()
			local item, getPosition = point(Vector3.zero)
			zone:Track(item, getPosition)
			step(zone)
			item.Position = nil
			local exited = false
			zone.Exited:Connect(function()
				exited = true
			end)
			step(zone)
			expect(exited).toBe(true)
			zone:Destroy()
		end)

		t.it("Untrack fires Exited for an item that was inside", function()
			local zone = newBox()
			local item, getPosition = point(Vector3.zero)
			zone:Track(item, getPosition)
			step(zone)
			local exited
			zone.Exited:Connect(function(value)
				exited = value
			end)
			zone:Untrack(item)
			expect(exited).toBe(item)
			expect(zone:IsInside(item)).toBe(false)
			zone:Destroy()
		end)

		t.it("lets handlers untrack other items during a step", function()
			local zone = newBox()
			local a, getA = point(Vector3.zero)
			local b, getB = point(Vector3.zero)
			zone:Track(a, getA)
			zone:Track(b, getB)
			local entered = {}
			zone.Entered:Connect(function(item)
				table.insert(entered, item)
				if item == a then
					zone:Untrack(b)
				end
			end)
			step(zone)
			expect(entered).toEqual({ a })
			zone:Destroy()
		end)

		t.it("reports position callback errors and treats the item as outside", function()
			local errors = {}
			local zone = newZone({ CFrame = CFrame.new(), Size = Vector3.one }, {
				AutoUpdate = false,
				OnError = function(message)
					table.insert(errors, message)
				end,
			})
			zone:Track("broken", function()
				error("no position")
			end)
			step(zone)
			expect(zone:IsInside("broken")).toBe(false)
			expect(#errors).toBe(1)
			zone:Destroy()
		end)

		t.it("keeps working when OnError raises or a callback steps the zone again", function()
			local raise = true
			local zone = newZone({ CFrame = CFrame.new(), Size = Vector3.new(10, 10, 10) }, {
				AutoUpdate = false,
				OnError = function()
					if raise then
						error("handler failed")
					end
				end,
			})
			local a, getA = point(Vector3.zero)
			zone:Track(a, getA)
			zone:Track("broken", function()
				error("no position")
			end)
			if scheduled then
				-- Raised on its own thread, so other zones keep running.
				step(zone)
			else
				expect(function()
					step(zone)
				end).toThrow("handler failed")
			end
			expect(zone:IsInside(a)).toBe(true)
			raise = false

			-- A callback that steps the zone again must not disturb the step
			-- in progress.
			local nested = 0
			local b = { Position = Vector3.new(1, 0, 0) }
			zone:Track(b, function()
				nested += 1
				if nested == 1 then
					zone:Step()
				end
				return b.Position
			end)
			step(zone)
			expect(zone:IsInside(b)).toBe(true)
			a.Position = Vector3.new(100, 0, 0)
			step(zone)
			expect(zone:IsInside(a)).toBe(false)
			zone:Destroy()
		end)

		t.it("does not keep untracked items alive", function()
			local zone = newBox()
			local weak = setmetatable({}, { __mode = "k" })
			task.spawn(function()
				local item = { Position = Vector3.zero }
				weak[item] = true
				zone:Track(item, function()
					return item.Position
				end)
				step(zone)
				zone:Untrack(item)
			end)
			step(zone)
			expect(t.collected(weak)).toBe(true)
			zone:Destroy()
		end)
	end

	t.describe("enter and exit", function()
		enterAndExit(false)
	end)
	t.describe("enter and exit, through a scheduler", function()
		enterAndExit(true)
	end)

	t.describe("Untrack", function()
		t.it("keeps the tracking order and compacts what it removed", function()
			local zone = box()
			local items = {}
			for index = 1, 100 do
				local item, getPosition = point(Vector3.zero)
				items[index] = item
				zone:Track(item, getPosition)
			end
			local expected = {}
			for index, item in items do
				if index % 3 == 0 then
					table.insert(expected, item)
				else
					zone:Untrack(item)
				end
			end
			local late, getLate = point(Vector3.zero)
			zone:Track(late, getLate)
			table.insert(expected, late)
			local entered = {}
			zone.Entered:Connect(function(item)
				table.insert(entered, item)
			end)
			zone:Step()
			expect(entered).toEqual(expected)
			expect(zone:GetInside()).toEqual(expected)
			expect(#zone._order).toBe(#expected)
			-- Untracking after a compaction still removes the right item.
			zone:Untrack(expected[5])
			table.remove(expected, 5)
			expect(zone:GetInside()).toEqual(expected)
			zone:Destroy()
		end)

		t.it("does not grow when a zone that is never stepped keeps tracking and untracking", function()
			local zone = box()
			for _ = 1, 5000 do
				local item, getPosition = point(Vector3.zero)
				zone:Track(item, getPosition)
				zone:Untrack(item)
			end
			expect(#zone._order).toBeLessThan(40)
			zone:Destroy()
		end)

		t.it("stops listening for an instance's destruction", function()
			local zone = box()
			local part = Instance.new("Part")
			part.Position = Vector3.zero
			zone:Track(part)
			local first = zone._entries[part].connection
			zone:Untrack(part)
			expect(first.Connected).toBe(false)
			zone:Track(part)
			local second = zone._entries[part].connection
			zone:Destroy()
			expect(second.Connected).toBe(false)
			part:Destroy()
		end)
	end)

	t.describe("scheduler", function()
		local SHAPE = { CFrame = CFrame.new(), Size = Vector3.new(10, 10, 10) }

		local function manual(options)
			options = options or {}
			options.AutoUpdate = false
			return Zone.Scheduler.new(options)
		end

		-- A zone that logs `name` every time it is updated.
		local function logged(scheduler, log, name, interval, busyMs)
			local zone = Zone.new(SHAPE, { Scheduler = scheduler, Interval = interval or 0 })
			zone:Track(name, function()
				table.insert(log, name)
				local started = os.clock()
				repeat
					local busy = (os.clock() - started) * 1000 < (busyMs or 0)
				until not busy
				return nil
			end)
			return zone
		end

		t.it("validates its options", function()
			expect(function()
				Zone.Scheduler.new({ Budget = 0 })
			end).toThrow("Budget")
			expect(function()
				Zone.new(SHAPE, { Scheduler = {} })
			end).toThrow("must be a Zone.Scheduler")
			local scheduler = manual()
			expect(Zone.Scheduler.is(scheduler)).toBe(true)
			expect(Zone.Scheduler.is({})).toBe(false)
			expect(function()
				Zone.new(SHAPE, { Scheduler = scheduler, AutoUpdate = false })
			end).toThrow("AutoUpdate")
			expect(function()
				scheduler:Step(0 / 0)
			end).toThrow("seconds")
			scheduler:Destroy()
			expect(function()
				Zone.new(SHAPE, { Scheduler = scheduler })
			end).toThrow("destroyed")
		end)

		t.it("keeps each zone's interval without drifting", function()
			local scheduler = manual()
			local log = {}
			logged(scheduler, log, "fast", 0.1)
			logged(scheduler, log, "slow", 0.25)
			-- 10 seconds at 40 ms per frame. Restarting the interval at every
			-- update would give 0.12 s periods: 83 updates instead of 100.
			for _ = 1, 250 do
				scheduler:Step(0.04)
			end
			local fast, slow = 0, 0
			for _, name in log do
				if name == "fast" then
					fast += 1
				else
					slow += 1
				end
			end
			expect(fast).toBeCloseTo(100, 1)
			expect(slow).toBeCloseTo(40, 1)
			scheduler:Destroy()
		end)

		t.it("drops missed updates after a hitch instead of running a burst", function()
			local scheduler = manual()
			local log = {}
			logged(scheduler, log, "a", 0.1)
			scheduler:Step(5)
			expect(#log).toBe(1)
			scheduler:Step(0.01)
			expect(#log).toBe(1)
			scheduler:Step(0.1)
			expect(#log).toBe(2)
			scheduler:Destroy()
		end)

		t.it("over budget, runs the longest-waiting zones first and skips none", function()
			local scheduler = manual({ Budget = 1 })
			local log = {}
			for _, name in { "a", "b", "c" } do
				logged(scheduler, log, name, 0, 2)
			end
			scheduler:Step(0.01)
			expect(log).toEqual({ "a" })
			expect(scheduler:GetStats().Deferred).toBe(2)
			for _ = 1, 5 do
				scheduler:Step(0.01)
			end
			expect(log).toEqual({ "a", "b", "c", "a", "b", "c" })
			scheduler:Destroy()
		end)

		t.it("reads a built-in position once per frame, and custom callbacks every time", function()
			local scheduler = manual()
			local part = Instance.new("Part")
			part.Position = Vector3.new(100, 0, 0)
			local calls = 0
			local zones = {}
			for index = 1, 3 do
				zones[index] = Zone.new(SHAPE, { Scheduler = scheduler, Interval = 0 })
				zones[index]:Track(part)
				zones[index]:Track("custom", function()
					calls += 1
					return nil
				end)
			end
			scheduler:Step(0.01)
			expect(scheduler:GetStats().CacheHits).toBe(2)
			expect(calls).toBe(3)
			expect(next(scheduler._positions)).toBeNil()
			-- The next frame reads it again.
			part.Position = Vector3.zero
			scheduler:Step(0.01)
			for _, zone in zones do
				expect(zone:IsInside(part)).toBe(true)
			end
			scheduler:Destroy()
			part:Destroy()
		end)

		t.it("sees an item that a handler moved earlier in the same frame", function()
			local scheduler = manual()
			local part = Instance.new("Part")
			part.Position = Vector3.zero
			local first = Zone.new(SHAPE, { Scheduler = scheduler, Interval = 0 })
			local second = Zone.new(SHAPE, { Scheduler = scheduler, Interval = 0 })
			first:Track(part)
			second:Track(part)
			first.Entered:Connect(function()
				part.Position = Vector3.new(500, 0, 0)
			end)
			local entered = false
			second.Entered:Connect(function()
				entered = true
			end)
			scheduler:Step(0.01)
			expect(entered).toBe(false)
			scheduler:Destroy()
			part:Destroy()
		end)

		t.it("fires the same events in the same order as separate zones", function()
			local function run(scheduler)
				local rng = Random.new(7)
				local options = if scheduler then { Scheduler = scheduler, Interval = 0 } else { AutoUpdate = false }
				local log, zones, parts = {}, {}, {}
				for index = 1, 4 do
					zones[index] = Zone.new({ Position = Vector3.new(index * 5, 0, 0), Radius = 6 }, options)
					zones[index].Entered:Connect(function(part)
						table.insert(log, index .. "+" .. part.Name)
					end)
					zones[index].Exited:Connect(function(part)
						table.insert(log, index .. "-" .. part.Name)
					end)
				end
				for index = 1, 6 do
					parts[index] = Instance.new("Part")
					parts[index].Name = tostring(index)
					for _, zone in zones do
						zone:Track(parts[index])
					end
				end
				for _ = 1, 60 do
					for _, part in parts do
						part.Position = Vector3.new(rng:NextNumber(-10, 40), 0, 0)
					end
					if scheduler then
						scheduler:Step(0.01)
					else
						for _, zone in zones do
							zone:Step()
						end
					end
				end
				for _, zone in zones do
					zone:Destroy()
				end
				return log
			end
			local separate = run(nil)
			local scheduler = manual()
			expect(#separate).toBeGreaterThan(100)
			expect(run(scheduler)).toEqual(separate)
			expect(scheduler:GetStats().Zones).toBe(0)
			scheduler:Destroy()
		end)

		t.it("lets handlers create and destroy zones during a frame", function()
			local scheduler = manual()
			local log = {}
			local item, getPosition = point(Vector3.zero)
			local first = Zone.new(SHAPE, { Scheduler = scheduler, Interval = 0 })
			first:Track(item, getPosition)
			local doomed = logged(scheduler, log, "doomed")
			logged(scheduler, log, "last")
			first.Entered:Connect(function()
				doomed:Destroy()
				logged(scheduler, log, "added")
			end)
			scheduler:Step(0.01)
			expect(log).toEqual({ "last" })
			scheduler:Step(0.01)
			expect(log).toEqual({ "last", "last", "added" })
			expect(scheduler:GetStats().Zones).toBe(3)
			scheduler:Destroy()
		end)

		t.it("keeps running other zones when a position callback yields", function()
			local scheduler = manual()
			local log = {}
			local stuck = Zone.new(SHAPE, { Scheduler = scheduler, Interval = 0 })
			local waiting
			stuck:Track("stuck", function()
				if waiting == nil then
					waiting = coroutine.running()
					coroutine.yield()
				end
				return Vector3.zero
			end)
			logged(scheduler, log, "other")
			task.spawn(function()
				scheduler:Step(0.01)
			end)
			expect(log).toEqual({})
			scheduler:Step(0.01)
			scheduler:Step(0.01)
			expect(#log).toBeGreaterThan(1)
			expect(stuck:IsInside("stuck")).toBe(true)
			task.spawn(waiting)
			local before = #log
			scheduler:Step(0.01)
			expect(#log).toBe(before + 1)
			scheduler:Destroy()
		end)

		t.it("stops its zones when destroyed, during a frame too, and they stay usable", function()
			local scheduler = manual()
			local log = {}
			local item, getPosition = point(Vector3.zero)
			local first = Zone.new(SHAPE, { Scheduler = scheduler, Interval = 0 })
			first:Track(item, getPosition)
			local second = logged(scheduler, log, "second")
			first.Entered:Connect(function()
				scheduler:Destroy()
			end)
			scheduler:Step(0.01)
			scheduler:Step(0.01)
			expect(log).toEqual({})
			second:Step()
			expect(log).toEqual({ "second" })
			second:Destroy()
			first:Destroy()
			scheduler:Destroy()
		end)

		t.it("updates on Heartbeat with one connection", function()
			local scheduler = Zone.Scheduler.new()
			local log = {}
			logged(scheduler, log, "a")
			logged(scheduler, log, "b")
			local deadline = os.clock() + 2
			while #log < 2 and os.clock() < deadline do
				task.wait()
			end
			expect(log[1]).toBe("a")
			expect(log[2]).toBe("b")
			scheduler:Destroy()
			expect(scheduler._connection.Connected).toBe(false)
		end)

		t.it("counts its work, and records it when given Metrics", function()
			local metrics = Constella.Debug.Metrics.new()
			local scheduler = manual({ Metrics = metrics })
			local log = {}
			logged(scheduler, log, "a")
			logged(scheduler, log, "b", 0.1)
			for _ = 1, 4 do
				scheduler:Step(0.03)
			end
			local stats = scheduler:GetStats()
			expect(stats.Zones).toBe(2)
			expect(stats.Frames).toBe(4)
			expect(stats.Steps).toBe(5)
			expect(stats.Deferred).toBe(0)
			expect(stats.TotalMs >= stats.MaxFrameMs and stats.MaxFrameMs > 0).toBe(true)
			local snapshot = metrics:Snapshot()
			expect(snapshot.Counters["Zone.Steps"]).toBe(5)
			expect(snapshot.Observations["Zone.FrameMs"].Count).toBe(4)
			metrics:SetEnabled(false)
			scheduler:Step(0.03)
			expect(metrics:Snapshot().Counters["Zone.Steps"]).toBe(5)
			scheduler:Destroy()
		end)

		t.it("keeps no destroyed zone or untracked item alive", function()
			local scheduler = manual()
			local alive = t.leaked(function()
				local objects, zones = {}, {}
				for index = 1, 50 do
					local item, getPosition = point(Vector3.zero)
					local zone = Zone.new(SHAPE, { Scheduler = scheduler, Interval = 0 })
					zone:Track(item, getPosition)
					zones[index] = zone
					table.insert(objects, item)
					table.insert(objects, zone)
				end
				scheduler:Step(0.01)
				return objects, function()
					for _, zone in zones do
						zone:Destroy()
					end
				end
			end)
			expect(alive).toBe(0)
			scheduler:Destroy()
		end)
	end)

	t.describe("instances", function()
		t.it("tracks a BasePart by its position and untracks it when destroyed", function()
			local zone = box()
			local part = Instance.new("Part")
			part.Position = Vector3.zero
			zone:Track(part)
			zone:Step()
			expect(zone:IsInside(part)).toBe(true)
			part:Destroy()
			task.wait()
			expect(zone:IsInside(part)).toBe(false)
			expect(#zone:GetInside()).toBe(0)
			zone:Destroy()
		end)

		t.it("follows a moving BasePart zone and dies with it", function()
			local zonePart = Instance.new("Part")
			zonePart.Size = Vector3.new(4, 4, 4)
			zonePart.CFrame = CFrame.new(0, 0, 0)
			local zone = Zone.new(zonePart, { AutoUpdate = false })
			expect(zone:Contains(Vector3.new(0, 0, 0))).toBe(true)
			zonePart.CFrame = CFrame.new(50, 0, 0)
			expect(zone:Contains(Vector3.new(0, 0, 0))).toBe(false)
			expect(zone:Contains(Vector3.new(50, 0, 0))).toBe(true)
			local destroyed = false
			zone.Entered:Connect(function() end)
			zonePart:Destroy()
			task.wait()
			destroyed = zone.Entered:IsDestroyed()
			expect(destroyed).toBe(true)
		end)

		t.it("requires getPosition for unknown item types", function()
			local zone = box()
			expect(function()
				zone:Track({})
			end).toThrow("pass getPosition")
			zone:Destroy()
		end)
	end)

	t.it("keeps its interval on Heartbeat without drifting", function()
		-- 1.5 frames per interval: restarting the interval at every update
		-- would update every 2nd frame instead of 2 frames out of 3.
		local interval = 1.5 / 60
		local zone = Zone.new({ CFrame = CFrame.new(), Size = Vector3.new(10, 10, 10) }, { Interval = interval })
		local steps, expected, clock = 0, 0, 0
		zone:Track("counter", function()
			steps += 1
			return nil
		end)
		local connection = game:GetService("RunService").Heartbeat:Connect(function(deltaTime)
			local before = clock // interval
			clock += deltaTime
			if clock // interval > before then
				expected += 1
			end
		end)
		local deadline = os.clock() + 5
		while clock < 1 and os.clock() < deadline do
			task.wait()
		end
		connection:Disconnect()
		zone:Destroy()
		expect(expected).toBeGreaterThan(5)
		expect(steps).toBeCloseTo(expected, 1)
	end)

	t.it("updates automatically on Heartbeat", function()
		local zone = Zone.new({ CFrame = CFrame.new(), Size = Vector3.new(10, 10, 10) }, { Interval = 0 })
		local item, getPosition = point(Vector3.zero)
		zone:Track(item, getPosition)
		local deadline = os.clock() + 2
		while not zone:IsInside(item) and os.clock() < deadline do
			task.wait()
		end
		expect(zone:IsInside(item)).toBe(true)
		zone:Destroy()
	end)
end
