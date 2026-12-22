-- Journal's shop: PortalShop's selling, carried over whole (Shop/Domain, Shop/Features), behind
-- Journal's Services tab. PortalShop was built on Ace3; this file stands in for the few parts of
-- AceAddon, AceEvent, AceTimer and AceLocale it used, so its code runs here unchanged.
local _, journal = ...

local ns = {}
journal.Shop = ns

ns.NAME = "Journal"
ns.PORTALSHOP_VERSION = "v4.2.0" -- the PortalShop this copies
ns.MEDIA = "Interface\\AddOns\\Journal\\Shop\\"
ns.RUNE_ITEM = 17032
ns.LIMINAL_SCROLL = 213548
ns.TELEPORT_RUNE = 17031
ns.TRADE_SLOTS = 6
ns.FOREVER = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
ns.CHANGED = "PORTALSHOP_CHANGED"
ns.PORTALS_CHANGED = "PORTALSHOP_PORTALS_CHANGED"
ns.PORTAL_OPENED = "PORTALSHOP_PORTAL_OPENED"
ns.OPEN_CHANGED = "PORTALSHOP_OPEN_CHANGED"
ns.INPUT = "PORTALSHOP_INPUT"
ns.SETTINGS_CHANGED = "PORTALSHOP_SETTINGS_CHANGED"
ns.SYNC_CHANNEL = "PortalShopSync" -- the same hidden channel, so PortalShop mages and Journal work together

-- Texts: a key is its own English text unless the locale file gives another.
ns.L = setmetatable({}, {
	__index = function(_, key)
		return key
	end,
	__newindex = function(list, key, value)
		rawset(list, key, value == true and key or value)
	end,
})

-- Demo mode filled the window with made-up customers: Journal keeps to real ones.
ns.Demo = {
	Active = function()
		return false
	end,
	Figures = function()
		return nil
	end,
	Toggle = function() end,
}

-- Calls a handler the way Ace did: a method name on the object, or a function.
local function Call(object, handler, default, ...)
	if handler == nil then
		handler = default
	end
	if type(handler) == "string" then
		local method = object[handler]
		if method then
			return method(object, ...)
		end
	elseif type(handler) == "function" then
		return handler(...)
	end
end

local messages = {} -- message -> { [object] = handler }

local Module = {}
Module.__index = Module

function Module:RegisterEvent(event, handler)
	self.events[event] = handler or event
	pcall(self.frame.RegisterEvent, self.frame, event)
end

function Module:UnregisterEvent(event)
	self.events[event] = nil
	pcall(self.frame.UnregisterEvent, self.frame, event)
end

function Module:RegisterMessage(message, handler)
	messages[message] = messages[message] or {}
	messages[message][self] = handler or message
end

function Module:UnregisterMessage(message)
	if messages[message] then
		messages[message][self] = nil
	end
end

function Module:SendMessage(message, ...)
	for object, handler in pairs(messages[message] or {}) do
		local ok, problem = pcall(Call, object, handler, nil, message, ...)
		if not ok then
			geterrorhandler()(problem)
		end
	end
end

-- A timer: { cancelled }, run by C_Timer. ScheduleTimer(handler, delay, ...)
local function Schedule(object, handler, delay, ...)
	local timer = { args = { n = select("#", ...), ... } }
	local function Fire()
		if not timer.cancelled then
			Call(object, handler, nil, unpack(timer.args, 1, timer.args.n))
		end
	end
	C_Timer.After(math.max(0.01, delay or 0), Fire)
	return timer
end

function Module:ScheduleTimer(handler, delay, ...)
	return Schedule(self, handler, delay, ...)
end

function Module:ScheduleRepeatingTimer(handler, delay, ...)
	local object, args = self, { n = select("#", ...), ... }
	local timer = {}
	timer.ticker = C_Timer.NewTicker(math.max(0.01, delay or 0), function()
		if not timer.cancelled then
			Call(object, handler, nil, unpack(args, 1, args.n))
		end
	end)
	return timer
end

function Module:CancelTimer(timer)
	if timer then
		timer.cancelled = true
		if timer.ticker and timer.ticker.Cancel then
			timer.ticker:Cancel()
		end
	end
end

local modules = {}

local addon = setmetatable({ events = {}, frame = CreateFrame("Frame") }, Module)
ns.addon = addon

-- NewModule(name, "AceEvent-3.0", ...): the libraries it names beyond events and timers
-- (AceComm, AceSerializer for working with other mages) are embedded from Journal's Libs.
function addon:NewModule(name, ...)
	local module = setmetatable({ name = name, events = {}, frame = CreateFrame("Frame") }, Module)
	module.frame:SetScript("OnEvent", function(_, event, ...)
		local ok, problem = pcall(Call, module, module.events[event], event, event, ...)
		if not ok then
			geterrorhandler()(problem)
		end
	end)
	for index = 1, select("#", ...) do
		local library = select(index, ...)
		local stub = (library == "AceComm-3.0" or library == "AceSerializer-3.0") and LibStub and LibStub(library, true)
		if stub then
			stub:Embed(module)
		end
	end
	table.insert(modules, module)
	return module
end

-- PortalShop opened its saved settings as the addon loaded, and started its modules at login.
local starter = CreateFrame("Frame")
starter:RegisterEvent("ADDON_LOADED")
starter:RegisterEvent("PLAYER_LOGIN")
starter:SetScript("OnEvent", function(_, event, name)
	if event == "ADDON_LOADED" and name == "Journal" then
		ns.db = ns.Database.Open()
	elseif event == "PLAYER_LOGIN" and not ns.started then
		ns.db = ns.db or ns.Database.Open()
		local own = ns.UnitFullName("player")
		ns.playerKey = own and ns.Key(own) or ""
		for _, module in ipairs(modules) do
			if module.OnEnable then
				local ok, problem = pcall(module.OnEnable, module)
				if not ok then
					geterrorhandler()(problem)
				end
			end
		end
		ns.started = true
	end
end)
