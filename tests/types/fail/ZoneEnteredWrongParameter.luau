--!strict
-- Type test: luau-lsp must report the error named on the expect line.
-- expect: Expected this to be 'string', but got 'Player'
-- Never run: this file isn't part of any place.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Constella = require(ReplicatedStorage.Packages.Constella)

-- Entered passes what the zone tracks.
local zone: Constella.Zone<Player> = Constella.Zone.new({ Position = Vector3.zero, Radius = 5 })
zone.Entered:Connect(function(name: string)
	print(name)
end)
