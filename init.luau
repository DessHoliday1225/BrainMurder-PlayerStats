--!strict
-- By VLANDRO for HD
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
-- Location where stats will be stored
local StatsFolder = ReplicatedStorage.Runtime.Stats

local IS_STUDIO = RunService:IsStudio()

export type StatHolder = Player | number
-- Players data are writen with like: [userId]: value
-- So to retrieve key (or attribute name) we need userId
local function getHolder(holder: StatHolder)
	if typeof(holder) == "Instance" and holder:IsA("Player") then
		if IS_STUDIO then
			return tostring(math.abs(holder.UserId))
		end
		return tostring(holder.UserId)
	elseif typeof(holder) == "number" then
		-- Need for compatibility with studio test mode (Where players id is negative)
		if IS_STUDIO then
			return tostring(math.abs(holder))
		end
		return tostring(holder)
	end
	error("StatHolder expected, got " .. typeof(holder))
end
-- Base class for all typed-stats
-- Stats are working with instance attributes
-- This helps replicating changes to client with low network latency
-- It is also worth remembering that client can change stats LOCALY ONLY
-- Because it is not will be replicated to server and used by it in calculations
-- Also, the player(exploiter) has the opportunity to know stats of other players
-- But this is not dangerous usually. This behavior are usually is convenient for some features
-- So if you need to store some important secret data - do not use PlayerStats
-- Since it is using roblox attributes all of the restrictions of them are also applied!
-- (Such as naiming restrictions and storing values)
local Stat = {} do
	-- Value that will be set to stat when player record is removing (due to player leaving)
	Stat.REMOVED_VALUE = "REMOVED"
	Stat.__index = Stat
	-- Default constructor
	function Stat.new(statsContainer: Instance, name: string, type: string, initValue: any)
		assert(typeof(statsContainer) == "Instance")
		assert(typeof(name) == "string")
		assert(typeof(type) == "string")
		assert(typeof(initValue) == type)

		local folder
		-- If we are on the client we need to
		-- Wait for the server to create stat folder
		-- So server and client would be in sync
		if RunService:IsClient() then
			folder = statsContainer:WaitForChild(name)
		else
			folder = Instance.new("Folder")
			folder.Name = name
		end
		folder.Parent = statsContainer

		local newStat = {
			name = name,
			type = type,
			initValue = initValue,
			folder = folder,
		}
		return setmetatable(newStat, Stat)
	end
	-- Returns some stat holder value
	function Stat:get(holder: StatHolder)
		local folder = self.folder
		local value = folder:GetAttribute(getHolder(holder))

		-- If there is no record for this holder
		-- Or stat record is removing
		-- Then just returning initValue
		if value == nil or value == Stat.REMOVED_VALUE then
			value = self.initValue
		end
		return value
	end
	-- Sets some stat holder value to passed value
	function Stat:set(holder: StatHolder, newValue: any)
		assert(typeof(newValue) == self.type)

		local folder = self.folder
		folder:SetAttribute(getHolder(holder), newValue)
	end
	-- Resets stat holder value to initValue
	function Stat:resetToDefault(holder: StatHolder)
		local attributeName = getHolder(holder)

		local folder = self.folder
		folder:SetAttribute(attributeName, self.initValue)
	end
	-- Start process of removing stat holder record
	function Stat:remove(holder: StatHolder)
		local attributeName = getHolder(holder)

		local folder = self.folder
		folder:SetAttribute(attributeName, Stat.REMOVED_VALUE)
	end
	-- Calls passed function when stat holder record value is changed
	function Stat:bindToChange(
		holder: StatHolder,
		functionToBind: (newValue: any) -> ()
	): RBXScriptConnection
		assert(typeof(functionToBind) == "function")
		local attributeName = getHolder(holder)

		local folder = self.folder :: Folder

		local connection
		connection = folder:GetAttributeChangedSignal(attributeName):Connect(function()
			-- Getting new value
			local value = folder:GetAttribute(attributeName)
			-- If value is indicates us that record should be removed
			-- Then we need to clear stat holder record
			-- And disconnect connection, preventing memory leak
			if value == Stat.REMOVED_VALUE or value == nil then
				connection:Disconnect()
				folder:SetAttribute(attributeName, nil)
				return
			end
			-- Calling function passing new value to it
			functionToBind(value)
		end)
		return connection
	end
	-- Calls passed function when someone record value is changed
	function Stat:bindToGlobalChange(
		functionToBind: (holderUserId: number, newValue: any) -> ()
	) : RBXScriptConnection
		local folder = self.folder :: Folder

		local connection
		connection = folder.AttributeChanged:Connect(function(holderString: string)
			-- Getting new value
			local value = folder:GetAttribute(holderString)
			-- If value is indicates us that record should be removed
			-- Then we need to clear stat holder record
			-- And disconnect connection, preventing memory leak
			if value == Stat.REMOVED_VALUE or value == nil then
				folder:SetAttribute(holderString, nil)
				return
			end
			-- Calling function passing new value to it
			functionToBind(tonumber(holderString) :: number, value)
		end)
		return connection
	end
end

-- Class that working with boolean-typed stats
-- Provides some useful features to work with booleans
-- Such as negation or seting the value either to true or false with one function
local Flag = {}
setmetatable(Flag, {__index = Stat})
do
	-- Default constructor
	function Flag.new(statsContainer: Instance, name: string, initValue: boolean)
		local self = Stat.new(statsContainer, name, "boolean", initValue)
		return setmetatable(self, {__index = Flag})
	end
	-- Negates current stat value
	-- So if it was true it will be false and vice versa
	function Flag:negate(holder: StatHolder)
		local currentValue = self:get(holder)
		self:set(holder, not currentValue)
	end
	-- Sets stat value to true (enables flag)
	function Flag:on(holder: StatHolder)
		self:set(holder, true)
	end
	-- Sets stat value to false (disables flag)
	function Flag:off(holder: StatHolder)
		self:set(holder, false)
	end
	-- Returns stat value as integer (1 or 0)
	function Flag:getIntRepresentation(holder: StatHolder)
		return if self:get(holder) then 1 else 0
	end
end

-- Class that working with number-typed stats
-- Provides some useful features to work with numbers
-- Such ass math operations: addition, subtraction, multiplication and even rounding number
-- Also provides checking for the number range (min, max) that prevents some unexpected behavior
-- Provides new binding for the number only values: bindings to increase and decrease
local NumberStat = {}
setmetatable(NumberStat, {__index = Stat})
do
	-- Default constructor
	function NumberStat.new(statsContainer: Instance, name: string, initValue: number, max: number?, min: number?)
		if max then
			assert(typeof(max) == "number")
		end
		if min then
			assert(typeof(min) == "number")
		end

		local self = Stat.new(statsContainer, name, "number", initValue)
		self._max = max or math.huge
		self._min = min or -math.huge
		return setmetatable(self, {__index = NumberStat})
	end
	-- Sets stat value to passed one
	-- Clamps value in the range of max and min values allowed for this stat
	function NumberStat:set(holder: StatHolder, value: number)
		local minValue = self:getMin()
		local maxValue = self:getMax()

		local newValue = math.clamp(value, minValue, maxValue)
		-- Calling for set function in the base class
		-- Because we overrided it in child class
		self.__index.set(self, holder, newValue)
	end
	-- Adds passed number to current stat value
	function NumberStat:add(holder: StatHolder, value: number)
		local currrentValue = self:get(holder)
		self:set(holder, currrentValue + value)
	end
	-- Subtracts passed number from current stat value
	function NumberStat:sub(holder: StatHolder, value: number)
		local currrentValue = self:get(holder)
		self:set(holder, currrentValue - value)
	end
	-- Multiplies current stat value by passed number 
	function NumberStat:multiply(holder: StatHolder, value: number)
		local currrentValue = self:get(holder)
		self:set(holder, currrentValue * value)
	end
	-- Rounds current stat value
	function NumberStat:round(holder: StatHolder)
		local currrentValue = self:get(holder)
		self:set(holder, math.round(currrentValue))
	end
	-- Calls passed function when new stat value is greater than previous value
	function NumberStat:bindToIncrease(holder: StatHolder, functionToBind: (prev: number, new: number) -> ()): RBXScriptConnection
		local previousValue = self:get(holder)

		local connection
		-- Binding to stat change
		connection = self:bindToChange(holder, function()
			local newValue = self:get(holder)
			-- We need to rewrite previous value firstly as soon as possible
			-- Becuase next event can fire faster
			-- Than this function stops execution
			-- (Becuase of roblox events nature)
			local currentPreviousValue = previousValue
			previousValue = newValue
			-- Checking if new value is not less than or equal to previous value
			if currentPreviousValue >= newValue then
				return
			end
			-- New value is greater than previous
			-- Calling binded function
			-- Passing previous value and new one
			functionToBind(currentPreviousValue, newValue)
		end)
		-- We don't need to worry about connection here
		-- Because base class already does that for us
		-- In the bindToChange method
		return connection
	end
	function NumberStat:bindToDecrease(holder: StatHolder, functionToBind: (prev: number, new: number) -> ()): RBXScriptConnection
		local previousValue = self:get(holder)

		local connection
		-- Binding to stat change
		connection = self:bindToChange(holder, function()
			local newValue = self:get(holder)
			-- We need to rewrite previous value firstly as soon as possible
			-- Becuase next event can fire faster
			-- Than this function stops execution
			-- (Becuase of roblox events nature)
			local currentPreviousValue = previousValue
			previousValue = newValue
			-- Checking if new value is not greater than or equal to previous value
			if currentPreviousValue <= newValue then
				return
			end
			-- New value is less than previous
			-- Calling binded function
			-- Passing previous value and new one
			functionToBind(currentPreviousValue, newValue)
		end)
		-- We don't need to worry about connection here
		-- Because base class already does that for us
		-- In the bindToChange method
		return connection
	end
	-- Returns stat max allowed value
	function NumberStat:getMax()
		return self._max :: number
	end
	-- Returns stat min allowed value
	function NumberStat:getMin()
		return self._min :: number
	end
end

-- PlayerStats module is used for store player values
-- It is also can be connected with data stores
local PlayerStats = {}
PlayerStats.Stats = {
	-- To create new stat that would store some data
	-- You need to simply type in here like that:
	-- SOME_STAT_NAME = DESIRED_STAT_TYPE.new("SOME_STAT_NAME", INIT_VALUE, ...),
	Coins = NumberStat.new(StatsFolder, "Coins", 0),
	Wins = NumberStat.new(StatsFolder, "Wins", 0),

	DailyRewardStreak = NumberStat.new(StatsFolder, "DailyRewardStreak", 0, 7, 0),
	NewDailyRewardLastTime = NumberStat.new(StatsFolder, "NewDailyRewardLastTime", 0, math.huge, 0),

	TotalCorrectAnswers = NumberStat.new(StatsFolder, "TotalCorrectAnswers", 0),
	CorrectAnswerStreak = NumberStat.new(StatsFolder, "CorrectAnswerStreak", 0),

	EquippedChair = Stat.new(StatsFolder, "EquippedChair", "string", "DefaultChair"),
	EquippedMicrophone = Stat.new(StatsFolder, "EquippedMicrophone", "string", "DefaultMicro"),

	IsReviveGranted = Flag.new(StatsFolder, "IsReviveGranted", false),
	IsInGroup = Flag.new(StatsFolder, "IsInGroup", false),
	IsInGame = Flag.new(StatsFolder, "IsInGame", false),

	BeATeacherAbilityCount = NumberStat.new(StatsFolder, "BeATeacherAbilityCount", 0),
}

if RunService:IsServer() then
	-- Assigns player to all stat folder with default value or loaded value
	-- Must be called after player profile loaded (via Profiles module)
	function PlayerStats:_assignPlayer(player: Player)
		-- Reseting stat values to default so client can view them
		for _, stat in pairs(PlayerStats.Stats) do
			stat:resetToDefault(player)
		end
	end
	-- Removes all player stats from folder
	-- Disconnects all connections linked to player
	function PlayerStats:_unassignPlayer(player: Player)
		for _, stat in pairs(PlayerStats.Stats) do
			stat:remove(player)
		end
	end
end

return PlayerStats
