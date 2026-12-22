-- The shop's saved data, as PortalShop kept it (Core/Database.lua), inside Journal's:
-- JournalDB.shop.profile holds the settings, shared by every character like PortalShop's
-- Default profile; JournalDB.shop.global the block list, reports and log. Its takings are
-- JournalDB.portals, the record the Gold page has shown since Journal first read PortalShop's.
-- What PortalShop saved comes across once: its settings, block list and reports, and every day
-- of its takings, with each sale.
local _, journal = ...
local ns = journal.Shop

local Database = {}
ns.Database = Database

local KEEP_SALES_DAYS = 400
local DAY_SECONDS = 86400
local DEFAULT_MINIMAP_ANGLE = 200

-- PortalShop's defaults, then the user's own settings from it win (see Import).
local DEFAULTS = {
	profile = {
		price = 4000,
		supplies = false,
		supplyPrice = 3000,
		supplyFill = true,
		adSupplies = true,
		adPickup = true,
		autoInvite = true,
		readChannels = true,
		inviteChat = false,
		autoOffer = true,
		holdWhileOpen = false,
		autoRaid = true,
		markSelf = false,
		markIcon = 1,
		autoKick = true,
		quiet = true, -- Journal starts silent: whispers are a choice
		pickUp = false,
		pickupPrice = 10000,
		adTrade = true,
		adServices = true,
		adGeneral = false,
		adYell = false,
		declineInvites = true,
		retryBusy = false, -- one invite; someone in another group whispers again when free
		paidSound = true,
		adEvery = 60,
		adText = "",
		runeWarn = 5,
		replyDelay = 0,
		runesFree = false,
		castKey = "",
		shown = true,
		sync = false,
		shareReports = false, -- a report names a player to strangers: your choice
		payFirst = true,
		adChannels = {},
		whisperText = {},
		whisperOff = {},
		minimap = { hide = true, minimapPos = DEFAULT_MINIMAP_ANGLE },
	},
	global = { blocked = {}, blockInfo = {}, reports = {}, log = {} },
}

local function Copy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, inner in pairs(value) do
		copy[key] = Copy(inner)
	end
	return copy
end

-- Tables are made in place; plain values fall back to the defaults, like AceDB.
local function WithDefaults(saved, defaults)
	for key, value in pairs(defaults) do
		if type(value) == "table" and type(saved[key]) ~= "table" then
			saved[key] = Copy(value)
		end
	end
	return setmetatable(saved, { __index = defaults })
end

-- The profile PortalShop used for this character, or its Default.
local function PortalShopProfile(saved)
	local keys, profiles = saved.profileKeys or {}, saved.profiles or {}
	local name = UnitName("player")
	for key, profile in pairs(keys) do
		if type(key) == "string" and name and key:find(name, 1, true) == 1 and profiles[profile] then
			return profiles[profile]
		end
	end
	return profiles.Default
end

-- Every day of PortalShop's takings, with its sales; a day both kept takes the fuller one.
function Database.ImportStats(stats, from)
	if type(from) ~= "table" then
		return
	end
	for key, day in pairs(from.days or {}) do
		local known = stats.days[key]
		if type(day) == "table" and (not known or (day.gold or 0) > (known.gold or 0)
			or ((day.gold or 0) == (known.gold or 0) and #(day.sales or {}) > #(known.sales or {}))) then
			stats.days[key] = Copy(day)
		end
	end
	if (from.total or 0) >= (stats.total or 0) then
		stats.total, stats.count, stats.tips = from.total or 0, from.count or 0, from.tips or 0
		stats.pickups = from.pickups or stats.pickups
		for city, count in pairs(from.cities or {}) do
			stats.cities[city] = math.max(stats.cities[city] or 0, count)
		end
	end
end

local LOG_KEEP = 300 -- as PortalShop kept

-- PortalShop's switches that whisper, advertise, invite or talk to other mages are not taken over:
-- in Journal each one is your own choice, made here.
local SPEAKS = { quiet = true, autoAd = true, inviteChat = true, sync = true, shareReports = true, adYell = true,
	retryBusy = true }

local function Import(shop)
	local saved = PortalShopDB
	if type(saved) ~= "table" then
		return
	end
	if not shop.imported then
		local profile = PortalShopProfile(saved)
		for key, value in pairs(type(profile) == "table" and profile or {}) do
			if DEFAULTS.profile[key] ~= nil and not SPEAKS[key] then
				shop.profile[key] = Copy(value)
			end
		end
		local global = saved.global or {}
		for _, list in ipairs({ "blocked", "blockInfo", "reports" }) do
			for key, value in pairs(global[list] or {}) do
				shop.global[list][key] = shop.global[list][key] or Copy(value)
			end
		end
		shop.imported = time()
	end
	if not shop.importedLog then -- what PortalShop heard, before Journal listened
		local log = {}
		for _, entry in ipairs((saved.global or {}).log or {}) do
			table.insert(log, Copy(entry))
		end
		for _, entry in ipairs(shop.global.log) do
			table.insert(log, entry)
		end
		table.sort(log, function(a, b)
			return (a.stamp or 0) < (b.stamp or 0)
		end)
		while #log > LOG_KEEP do
			table.remove(log, 1)
		end
		shop.global.log = log
		shop.importedLog = time()
	end
	Database.ImportStats(Database.Stats(), (saved.global or {}).stats)
end

-- The takings, PortalShop's shape: { total, tips, count, days = { [YYYY-MM-DD] = { gold, count,
-- tips, open, first, last, sales } }, cities }.
function Database.Stats()
	JournalDB = JournalDB or {}
	JournalDB.portals = JournalDB.portals or {}
	local stats = JournalDB.portals
	stats.total, stats.count, stats.tips = stats.total or 0, stats.count or 0, stats.tips or 0
	stats.days, stats.cities = stats.days or {}, stats.cities or {}
	return stats
end

local function PruneSales(stats)
	local cutoff = Database.DayKey(time() - KEEP_SALES_DAYS * DAY_SECONDS)
	for key, day in pairs(stats.days) do
		if key < cutoff then
			day.sales = nil
		end
	end
end

function Database.Open()
	JournalDB = JournalDB or {}
	JournalDB.shop = JournalDB.shop or {}
	local shop = JournalDB.shop
	shop.profile, shop.global = shop.profile or {}, shop.global or {}
	for key, value in pairs(DEFAULTS.global) do
		shop.global[key] = shop.global[key] or Copy(value)
	end
	Import(shop)
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.shop = JournalCharDB.shop or {} -- this character's own: a pickup trip under way
	local db = { profile = WithDefaults(shop.profile, DEFAULTS.profile), global = shop.global, char = JournalCharDB.shop }
	db.global.stats = nil -- kept in JournalDB.portals, see Stats
	setmetatable(db.global, { __index = function(_, key)
		if key == "stats" then
			return Database.Stats()
		end
	end })
	if db.profile.thank == false then -- PortalShop's own upgrade of old settings
		db.profile.whisperOff.thanks = true
		db.profile.whisperOff.open = true
	end
	db.profile.thank = nil
	PruneSales(db.global.stats)
	return db
end

function Database.DayKey(stamp)
	return date("%Y-%m-%d", stamp)
end

local function NewDay()
	return { gold = 0, count = 0, tips = 0, open = 0, sales = {} }
end

local EMPTY_DAY = setmetatable({}, {
	__index = NewDay(),
	__newindex = function()
		error("read-only day")
	end,
})

function Database.Today(create)
	local days = Database.Stats().days
	local key = Database.DayKey()
	local day = days[key]
	if day then
		return day
	end
	if not create then
		return EMPTY_DAY
	end
	day = NewDay()
	days[key] = day
	return day
end

function Database.ResetStats()
	JournalDB.portals = { total = 0, tips = 0, count = 0, days = {}, cities = {} }
end

function Database.ClearBlocked()
	ns.db.global.blocked = {}
end
