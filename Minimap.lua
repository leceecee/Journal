-- A button on the edge of the minimap: a click opens or closes the book, a right click the
-- shop window (a character with services) or the settings. Drag it around the edge; where it sits is kept for every character alike.
-- The settings can hide it.
local _, ns = ...

local button

local function Place()
	local angle = math.rad(JournalDB.minimapAngle or 315) -- lower right, where other addons seldom sit
	local radius = Minimap:GetWidth() / 2 + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

-- Follows the mouse around the edge while dragged.
local function Follow()
	local x, y = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	local centerX, centerY = Minimap:GetCenter()
	JournalDB.minimapAngle = math.floor(math.deg(math.atan2(y / scale - centerY, x / scale - centerX)) + 0.5) % 360
	Place()
end

local function Create()
	button = CreateFrame("Button", "JournalMinimapButton", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	local back = button:CreateTexture(nil, "BACKGROUND")
	back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	back:SetSize(20, 20)
	back:SetPoint("TOPLEFT", 7, -5)
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
	icon:SetSize(17, 17)
	icon:SetPoint("TOPLEFT", 7, -6)
	local ring = button:CreateTexture(nil, "OVERLAY")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetScript("OnClick", function(_, mouse)
		if mouse == "RightButton" and #ns.MyServices() > 0 then
			ns.ToggleServicePane() -- the shop window: the one open for business, else the first
		elseif mouse == "RightButton" then
			ns.OpenSettings()
		else
			SlashCmdList.JOURNAL("")
		end
	end)
	button:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", Follow)
	end)
	button:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	button:SetScript("OnHide", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Journal")
		GameTooltip:AddLine("Click to open or close the book.", 1, 1, 1)
		GameTooltip:AddLine(#ns.MyServices() > 0 and "Right-click for your shop window." or "Right-click for the settings.", 1, 1, 1)
		GameTooltip:AddLine("Drag to move it around the map.", 0.7, 0.7, 0.7)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
end

-- Shows or hides the button as the settings want it.
function ns.UpdateMinimapButton()
	if not Minimap or not JournalDB then
		return
	end
	if not button then
		if not ns.Setting("minimapButton") then
			return
		end
		Create()
	end
	button:SetShown(ns.Setting("minimapButton"))
	Place()
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
	JournalDB = JournalDB or {}
	ns.UpdateMinimapButton()
end)
