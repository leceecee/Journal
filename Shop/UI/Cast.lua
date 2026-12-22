-- Ported from PortalShop (UI/CastButton.lua): what the one key does next, and the key itself.
-- PortalShop's rules are kept whole: the portal of the next paid customer, else a pickup with
-- a Scroll of Liminal Passage, else the way home, else marking yourself. Journal's window
-- (ServicePane.lua) draws the button; this file decides what it casts and what it says.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Customers, Templates = ns.Customers, ns.Templates

local Cast = ns.addon:NewModule("CastButton", "AceEvent-3.0")
ns.CastButton = Cast

local CAST_NAME = "JournalShopCastButton"
local MARK_NAME = "JournalShopMarkButton"
local MARK_MACRO = "/tm [@player] "
local USE_SCROLL = "/use [@%s] item:%d"
local RAID_MARK = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_"

local KEEP_KEYS = { PRINTSCREEN = true, BUTTON1 = true, BUTTON2 = true }
local PLAIN_KEYS = {
	"SPACE", "ENTER", "ESCAPE", "UP", "DOWN", "LEFT", "RIGHT", "MOUSEWHEELUP", "MOUSEWHEELDOWN",
	"TAB", "BACKSPACE", "DELETE", "INSERT", "HOME", "END", "PAGEUP", "PAGEDOWN", "MINUS", "EQUALS",
	"LSHIFT", "RSHIFT", "LCTRL", "RCTRL", "LALT", "RALT", "CAPSLOCK",
}
for code = string.byte("A"), string.byte("Z") do
	PLAIN_KEYS[#PLAIN_KEYS + 1] = string.char(code)
end
for digit = 0, 9 do
	PLAIN_KEYS[#PLAIN_KEYS + 1] = tostring(digit)
	PLAIN_KEYS[#PLAIN_KEYS + 1] = "NUMPAD" .. digit
end
for f = 1, 12 do
	PLAIN_KEYS[#PLAIN_KEYS + 1] = "F" .. f
end

Cast.NAME = CAST_NAME
Cast.RAID_MARK = RAID_MARK

local owner, button, markButton
local appliedCast, armedMark, castMarks, castPickup

local function markMacro()
	return MARK_MACRO .. ns.db.profile.markIcon
end

local function pickupTarget()
	if ns.Pickup:Scrolls() == 0 or Customers:Dealing() then
		return nil
	end
	return Customers:Away()
end

local function homeStep()
	if not ns.Pickup:GoingHome() then
		return nil
	end
	local home = ns.Pickup:Home()
	if home and ns.Portals:IsOpen(home) then
		return "portal"
	end
	local portal = ns.Pickup:HomeTeleport()
	if portal and ns.Pickup:CanTeleport() then
		return "teleport", portal
	end
	return "stuck", portal
end

local function castAction()
	local portal = Customers:Next()
	local spell = portal and portal.spellName or nil
	local away = not portal and pickupTarget() or nil
	if away and not ns.IsResting() then
		away = nil
	end
	if not portal and not away then
		local step, home = homeStep()
		if step == "teleport" then
			spell = ns.SpellName(home.teleport)
		end
	end
	local use = away and string.format(USE_SCROLL, away.unit, ns.LIMINAL_SCROLL) or nil
	local marks = ns.Group:NeedsMark()
	if not marks and not use then
		return spell and "spell" or nil, spell, nil, false
	end
	local lines = {}
	if marks then
		lines[#lines + 1] = markMacro()
	end
	if spell then
		lines[#lines + 1] = "/cast " .. spell
	end
	if use then
		lines[#lines + 1] = use
	end
	return "macro", nil, table.concat(lines, "\n"), marks, away and away.key
end

local function applyCast()
	if not button then
		return
	end
	local kind, spell, macro, marks, away = castAction()
	local wanted = tostring(kind) .. "|" .. tostring(spell) .. "|" .. tostring(macro)
	if wanted == appliedCast then
		castPickup = away
		return
	end
	ns.Secure.Run("cast", function()
		button:SetAttribute("type", kind)
		button:SetAttribute("spell", spell)
		button:SetAttribute("macrotext", macro)
		appliedCast, castMarks, castPickup = wanted, marks, away
	end)
end

local function clicked()
	local away = castPickup and Customers:Find(castPickup)
	if away then
		ns.Pickup:Attempt(away)
	end
	if castMarks then
		ns.Group:MarkSent()
	end
	ns.Changed()
end

local function markKeys()
	local castKey = ns.db.profile.castKey
	local keys, seen = {}, {}
	local function add(key)
		if type(key) == "string" and key ~= "" and not KEEP_KEYS[key] and key ~= castKey and not seen[key] then
			seen[key] = true
			keys[#keys + 1] = key
		end
	end
	for _, key in ipairs(PLAIN_KEYS) do
		add(key)
	end
	for i = 1, GetNumBindings() do
		local _, _, first, second = GetBinding(i)
		add(first)
		add(second)
	end
	return keys
end

local function applyMarkKeys()
	if not markButton then
		return
	end
	local wanted = ns.Group:NeedsMark() and ns.db.profile.markIcon or nil
	if wanted == armedMark then
		return
	end
	ns.Secure.Run("mark", function()
		ClearOverrideBindings(markButton)
		markButton:SetAttribute("macrotext", wanted and (MARK_MACRO .. wanted) or nil)
		if wanted then
			for _, key in ipairs(markKeys()) do
				SetOverrideBindingClick(markButton, true, key, MARK_NAME, "LeftButton")
			end
		end
		armedMark = wanted
	end)
end

local function buildMarkButton()
	local mark = CreateFrame("Button", MARK_NAME, UIParent, "SecureActionButtonTemplate")
	mark:SetSize(1, 1)
	mark:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -10, 10)
	mark:EnableMouse(false)
	mark:SetAttribute("type", "macro")
	mark:RegisterForClicks("AnyDown", "AnyUp")
	mark:HookScript("PostClick", function(_, _, down)
		if down then
			return
		end
		ns.Group:MarkSent()
		applyMarkKeys()
		ns.Changed()
	end)
	return mark
end

-- The cast key works while Journal's shop window is open, as PortalShop's did with its window.
function Cast:ApplyKey()
	if not owner then
		return
	end
	ns.Secure.Run("castKey", function()
		ClearOverrideBindings(owner)
		local key = ns.db.profile.castKey
		if key ~= "" and owner:IsShown() and journal.SellsShop() then -- no portals here: the key stays the player's
			SetOverrideBindingClick(owner, true, key, CAST_NAME, "LeftButton")
		end
	end)
end
journal.ApplyCastKey = function()
	Cast:ApplyKey()
end

-- button: a SecureActionButtonTemplate named Cast.NAME, made by the window; owner: the window.
function Cast:Attach(window, castButton)
	owner, button = window, castButton
	button:HookScript("PostClick", function(self, _, down)
		if down or self:GetAttribute("type") ~= "macro" then
			return
		end
		clicked()
	end)
	markButton = markButton or buildMarkButton()
	applyCast()
end

local function paidLine(portal)
	local names = {}
	for _, customer in ipairs(Customers:WithStatus("paid", portal.key)) do
		names[#names + 1] = Templates.FirstName(customer.name)
	end
	if #names == 1 then
		return string.format(L["%s has paid"], names[1])
	elseif #names == 2 then
		return string.format(L["%s and %s have paid"], names[1], names[2])
	elseif #names > 2 then
		return string.format(L["%s, %s and %d more have paid"], names[1], names[2], #names - 2)
	end
	return ""
end

local function idleLine()
	local away = Customers:Away()
	if away then
		return string.format(L["%s waits in %s"], Templates.FirstName(away.name), away.zone or L["another zone"]),
			L["No Scroll of Liminal Passage in your bags"]
	end
	local owing = Customers:WithStatus("joined")[1]
	if owing then
		return L["Waiting for payment"],
			string.format(L["%s owes %s"], Templates.FirstName(owing.name), ns.Lines.Coins(Customers:Owed(owing)))
	end
	local invited = Customers:WithStatus("invited")[1]
	if invited then
		return string.format(L["Waiting for %s"], Templates.FirstName(invited.name)), L["Invite sent"]
	end
	if not journal.IsServiceOn("portals") then
		return L["Portals are off"], L["Turn Portals on in the Services tab"]
	end
	if not ns.Portals:Any() then
		return L["Food and water only"], L["You know no portal spell yet"]
	end
	return L["No portal due"], L["Lights up once someone pays"]
end

-- What the button shows: { icon, title, sub, isLive }. icon nil: nothing to show.
function Cast:Look()
	local portal = Customers:Next()
	local away = not portal and pickupTarget()
	local step, home
	if not portal and not away then
		step, home = homeStep()
	end
	if portal then
		return { icon = ns.SpellIcon(portal.spell), title = portal.name, sub = paidLine(portal), isLive = true }
	elseif away then
		local where = away.zone or L["another zone"]
		local title = string.format(L["Pick up %s"], Templates.FirstName(away.name))
		if not ns.IsResting() then
			return { icon = ns.ItemIcon(ns.LIMINAL_SCROLL), title = title, sub = L["Rest in an inn or a city first"] }
		end
		local sub = string.format(L["%s, %d scrolls left"], where, ns.Pickup:Scrolls())
		if away.restAsked then
			sub = string.format(L["%s, asked to go into the inn"], where)
		end
		return { icon = ns.ItemIcon(ns.LIMINAL_SCROLL), title = title, sub = sub, isLive = true }
	elseif step then
		local name = ns.Pickup:HomeName()
		if not name then
			return { title = L["Go back to a city"], sub = L["Ads and invites wait until then"] }
		elseif step == "portal" then
			local open = ns.PortalByKey(ns.Pickup:Home())
			return { icon = ns.SpellIcon(open.spell), title = L["Step into your portal"],
				sub = string.format(L["It takes you home to %s"], name), isLive = true }
		elseif step == "teleport" then
			return { icon = ns.SpellIcon(home.teleport), title = L["Teleport home"],
				sub = string.format(L["Back to %s"], name), isLive = true }
		end
		return { icon = home and ns.SpellIcon(home.teleport), title = string.format(L["Go back to %s"], name),
			sub = home and L["No Rune of Teleportation"] or L["You know no teleport there"] }
	elseif ns.Group:NeedsMark() then
		return { icon = RAID_MARK .. ns.db.profile.markIcon, title = L["Mark yourself"],
			sub = L["Your next key press marks you"], isLive = true }
	end
	local first = ns.Portals:First()
	local title, sub = idleLine()
	return { icon = first and ns.SpellIcon(first.spell), title = title, sub = sub }
end

function Cast:Refresh()
	applyCast()
end

function Cast:OnEnable()
	self:RegisterMessage(ns.CHANGED, applyMarkKeys)
end
