--!strict
-- Type test: luau-lsp must report the error named on the expect line.
-- expect: Expected this to be 'Player', but got 'string'
-- Never run: this file isn't part of any place.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Constella = require(ReplicatedStorage.Packages.Constella)

-- A Zone<Player> tracks players only.
local zone: Constella.Zone<Player> = Constella.Zone.new({ Position = Vector3.zero, Radius = 5 })
zone:Track("Alice")
