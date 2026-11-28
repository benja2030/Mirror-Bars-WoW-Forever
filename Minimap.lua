-- Mirror Bars: minimap icon
-- Uses LibDBIcon (the library most addons use for their minimap icon) when
-- another addon has loaded it, so the icon looks and behaves like the rest
-- and works with minimap button collectors. If it isn't loaded, we draw an
-- icon with the same look ourselves.

local ADDON_NAME, ns = ...

local ICON = ns.ICON
local LIB_NAME = "MirrorBars"

local libIcon -- LibDBIcon, when available
local button  -- our own icon, when LibDBIcon isn't available

local function OnClick(_, mouseButton)
	if mouseButton == "RightButton" then
		ns.SetUnlocked(not ns.IsUnlocked())
		ns.Print(ns.IsUnlocked() and "unlocked. Drag the copies to move them." or "locked.")
	else
		ns.ToggleOptions()
	end
end

local function FillTooltip(tooltip)
	tooltip:AddLine("Mirror Bars")
	tooltip:AddLine("|cffffffffLeft-click:|r options", 1, 0.82, 0)
	tooltip:AddLine("|cffffffffRight-click:|r " .. (ns.IsUnlocked() and "lock" or "unlock to move"), 1, 0.82, 0)
end

---------------------------------------------------------------------------
-- Our own icon (same art and size LibDBIcon uses)
---------------------------------------------------------------------------

local function UpdatePosition()
	local angle = math.rad(ns.db.minimap.minimapPos or 220)
	local x, y = math.cos(angle), math.sin(angle)
	local w = Minimap:GetWidth() / 2 + 5
	local h = Minimap:GetHeight() / 2 + 5
	local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
	if shape == "SQUARE" then
		-- Slide along the edge of a square minimap
		x = math.max(-1, math.min(1, x * 1.4142))
		y = math.max(-1, math.min(1, y * 1.4142))
	end
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", x * w, y * h)
end

local function OnDragUpdate()
	local mx, my = Minimap:GetCenter()
	local px, py = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	px, py = px / scale, py / scale
	ns.db.minimap.minimapPos = math.deg(math.atan2(py - my, px - mx)) % 360
	UpdatePosition()
end

local function CreateOwnButton()
	button = CreateFrame("Button", "MirrorBarsMinimapButton", Minimap)
	button:SetFrameStrata("MEDIUM")
	if button.SetFixedFrameStrata then button:SetFixedFrameStrata(true) end
	button:SetFrameLevel(8)
	if button.SetFixedFrameLevel then button:SetFixedFrameLevel(true) end
	button:SetSize(31, 31)
	button:RegisterForClicks("AnyUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

	local overlay = button:CreateTexture(nil, "OVERLAY")
	overlay:SetSize(50, 50)
	overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	overlay:SetPoint("TOPLEFT")

	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetSize(24, 24)
	background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	background:SetPoint("TOPLEFT", 7, -5)

	local icon = button:CreateTexture(nil, "ARTWORK")
	-- The logo has a transparent background, so it's shown whole (no crop)
	icon:SetSize(20, 20)
	icon:SetTexture(ICON)
	icon:SetPoint("TOPLEFT", 6, -5)
	button.icon = icon

	button:SetScript("OnClick", OnClick)
	-- Pressed: nudge the icon down a little, like other minimap buttons
	button:SetScript("OnMouseDown", function() icon:SetPoint("TOPLEFT", 7, -6) end)
	button:SetScript("OnMouseUp", function() icon:SetPoint("TOPLEFT", 6, -5) end)
	button:SetScript("OnDragStart", function(self)
		self:LockHighlight()
		self:SetScript("OnUpdate", OnDragUpdate)
		GameTooltip:Hide()
	end)
	button:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
		self:UnlockHighlight()
		icon:SetPoint("TOPLEFT", 6, -5)
	end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		FillTooltip(GameTooltip)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)

	UpdatePosition()
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------

function ns.UpdateMinimapIcon()
	local hide = ns.db.minimap.hide
	if libIcon then
		if hide then libIcon:Hide(LIB_NAME) else libIcon:Show(LIB_NAME) end
	elseif button then
		button:SetShown(not hide)
	end
end

local function SetupMinimap()
	local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
	local DBI = LibStub and LibStub("LibDBIcon-1.0", true)

	if LDB and DBI then
		local ok = pcall(function()
			local object = LDB:NewDataObject(LIB_NAME, {
				type = "launcher",
				text = "Mirror Bars",
				icon = ICON,
				OnClick = OnClick,
				OnTooltipShow = FillTooltip,
			})
			DBI:Register(LIB_NAME, object, ns.db.minimap)
		end)
		if ok then
			libIcon = DBI
		end
	end

	if not libIcon then
		CreateOwnButton()
	end
	ns.UpdateMinimapIcon()
end

table.insert(ns.OnSetup, SetupMinimap)
