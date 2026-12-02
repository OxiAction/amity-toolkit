--[[
	Amity module: Druid Mana Bar
	============================
	Druids only: a mana bar that stays visible in Cat, Bear and other forms,
	where the player frame shows energy or rage instead of mana.

	The bar looks like the mana bar on the player frame and sits right below it
	by default. Its position is stored as an offset from that Blizzard bar, so
	it stays with the player frame when the frame moves. It is unlocked and
	dragged from the panel.

	WoW Forever: power values can be secret, which tainted code must not compare
	or do math with. They are only handed to widgets that accept secrets
	(StatusBar:SetMinMaxValues / SetValue, FontString:SetFormattedText); the
	percent comes from UnitPowerPercent with a 0-100 curve, as in Bar Text.
	Nothing is written into Blizzard's frames; the player frame's mana bar is
	only read (its position and size) and used as an anchor.
]]

local _, Amity = ...

local MANA            = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0
local UPDATE_INTERVAL = 0.1 -- seconds; mana ticks in forms don't always raise an event
local DEFAULT_OFFSET  = { 0, -8 } -- from the portrait mana bar's bottom left corner
local BAR_TEXTURE     = "Interface\\TargetingFrame\\UI-StatusBar"

local M = Amity:RegisterModule("druidmana", {
	title       = "Druid Mana Bar - Druid",
	notes       = "Druids only: a movable mana bar that stays visible in Cat and Bear Form.",
	description = "Druids only. In Cat, Bear and other forms the player frame shows energy or rage, so your mana "
		.. "is out of sight. This adds a mana bar right below the one on your portrait that keeps showing your "
		.. "mana in every form. Unlock it to drag it where you want it; it keeps its place next to the player frame.",
	defaults    = {
		showInCaster = true,   -- also while in caster form, where the player frame shows mana itself
		format       = "full", -- "full" = "cur/max pct%", "numeric", "percent", "none"
		width        = 0,      -- 0 = same as the portrait mana bar
		height       = 0,      -- 0 = same as the portrait mana bar
	},
})

local db -- AmityDB.druidmana
local f  -- the bar, created in Init (druids only)

local function IsSecret(v)
	return issecretvalue ~= nil and issecretvalue(v) == true
end

---------------------------------------------------------------------------
-- The player frame's mana bar (read only)
---------------------------------------------------------------------------

local function GetPortraitManaBar()
	local pf = PlayerFrame
	local bar = pf and (pf.manabar or pf.ManaBar)
	if not bar and pf and pf.PlayerFrameContent then
		local main = pf.PlayerFrameContent.PlayerFrameContentMain
		bar = main and main.ManaBarArea and main.ManaBarArea.ManaBar
	end
	return bar or PlayerFrameManaBar
end

-- The portrait bar's size, with sane fallbacks before the frame is laid out.
local function PortraitBarSize()
	local bar = GetPortraitManaBar()
	local w, h
	if bar then
		local ok, bw, bh = pcall(function() return bar:GetWidth(), bar:GetHeight() end)
		if ok and not IsSecret(bw) and not IsSecret(bh) then w, h = bw, bh end
	end
	if not w or w < 20 then w = 119 end
	if not h or h < 4 then h = 12 end
	return w, h
end

---------------------------------------------------------------------------
-- Text (secret safe, see Bar Text)
---------------------------------------------------------------------------

local pctCurve
local function GetPctCurve()
	if pctCurve then return pctCurve end
	if CurveConstants and CurveConstants.ScaleTo100 then
		pctCurve = CurveConstants.ScaleTo100
	elseif C_CurveUtil and C_CurveUtil.CreateCurve then
		local ok, curve = pcall(function()
			local c = C_CurveUtil.CreateCurve()
			if Enum and Enum.LuaCurveType then c:SetType(Enum.LuaCurveType.Linear) end
			c:AddPoint(0, 0)
			c:AddPoint(1, 100)
			return c
		end)
		if ok then pctCurve = curve end
	end
	return pctCurve
end

local function ManaPercent(cur, max)
	local curve = GetPctCurve()
	if UnitPowerPercent and curve then
		local ok, v = pcall(UnitPowerPercent, "player", MANA, false, curve)
		if ok and v ~= nil then return v end
	end
	-- plain numbers (older clients): work it out ourselves
	if not IsSecret(cur) and not IsSecret(max) and type(max) == "number" and max > 0 then
		return cur / max * 100
	end
end

local function SetText(cur, max)
	local fs, format = f.text, db.format
	local ok = false
	if format == "percent" then
		local pct = ManaPercent(cur, max)
		ok = pct ~= nil and pcall(fs.SetFormattedText, fs, "%d%%", pct)
	elseif format == "full" then
		local pct = ManaPercent(cur, max)
		ok = pct ~= nil and pcall(fs.SetFormattedText, fs, "%d/%d %d%%", cur, max, pct)
		if not ok then format = "numeric" end
	end
	if format == "numeric" then
		ok = pcall(fs.SetFormattedText, fs, "%d/%d", cur, max)
	end
	if not ok then fs:SetText("") end
	fs:SetShown(ok)
end

---------------------------------------------------------------------------
-- Bar
---------------------------------------------------------------------------

-- In a form that shows another power on the player frame (Cat, Bear, ...)?
local function InForm()
	local ok, powerType = pcall(UnitPowerType, "player")
	if not ok or powerType == nil or IsSecret(powerType) then return true end -- can't tell: show the bar
	return powerType ~= MANA
end

local function ShouldShow()
	if f.unlocked then return true end
	return db.showInCaster or InForm()
end

local function UpdateBar()
	if not f then return end
	if not ShouldShow() then
		f:Hide()
		return
	end
	f:Show()
	local cur, max = UnitPower("player", MANA), UnitPowerMax("player", MANA)
	if cur == nil or max == nil then return end
	-- StatusBar takes secret values as they are
	pcall(f.SetMinMaxValues, f, 0, max)
	pcall(f.SetValue, f, cur)
	SetText(cur, max)
end

-- Same scale as the player frame, so the bar matches the portrait bar.
local function ApplyScale()
	local ok, scale = pcall(function()
		return PlayerFrame:GetEffectiveScale() / UIParent:GetEffectiveScale()
	end)
	if ok and not IsSecret(scale) and scale and scale > 0 and math.abs(f:GetScale() - scale) > 0.001 then
		f:SetScale(scale)
	end
end

local function ApplySize()
	local w, h = PortraitBarSize()
	if db.width and db.width > 0 then w = db.width end
	if db.height and db.height > 0 then h = db.height end
	f:SetSize(w, h)
	local font, _, flags = f.text:GetFont()
	if font then f.text:SetFont(font, math.max(8, math.min(14, math.floor(h * 0.85))), flags) end
end

local function ApplyPosition()
	local offset = db.offset or DEFAULT_OFFSET
	local anchor = GetPortraitManaBar()
	f:ClearAllPoints()
	if anchor then
		f:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", offset[1], offset[2])
	elseif PlayerFrame then
		f:SetPoint("TOP", PlayerFrame, "BOTTOM", 0, 0)
	else
		f:SetPoint("CENTER", UIParent, "CENTER", 0, -150)
	end
end

-- After a drag: store where the bar is as an offset from the portrait mana bar.
local function SavePosition()
	local anchor = GetPortraitManaBar()
	if not anchor then return end
	local ok, x, y = pcall(function()
		local s, as = f:GetEffectiveScale(), anchor:GetEffectiveScale()
		return f:GetLeft() - anchor:GetLeft() * as / s, f:GetTop() - anchor:GetBottom() * as / s
	end)
	if ok and x and y and not IsSecret(x) and not IsSecret(y) then
		db.offset = { math.floor(x + 0.5), math.floor(y + 0.5) }
	end
	ApplyPosition()
end

local function SetUnlocked(on)
	f.unlocked = on
	f:EnableMouse(on)
	f.highlight:SetShown(on)
	f.label:SetShown(on)
	UpdateBar()
	Amity:UpdatePanel()
end

local function CreateBar()
	f = CreateFrame("StatusBar", "AmityDruidManaBar", UIParent)
	f:SetFrameStrata("LOW")
	f:SetStatusBarTexture(BAR_TEXTURE)
	local color = PowerBarColor and (PowerBarColor.MANA or PowerBarColor[MANA])
	if color then
		f:SetStatusBarColor(color.r, color.g, color.b)
	else
		f:SetStatusBarColor(0, 0, 1)
	end
	f:SetMinMaxValues(0, 1)
	f:SetValue(0)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:EnableMouse(false)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		SavePosition()
	end)
	f:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" and self.unlocked then SetUnlocked(false) end
	end)

	f.bg = f:CreateTexture(nil, "BACKGROUND")
	f.bg:SetAllPoints()
	f.bg:SetColorTexture(0, 0, 0, 0.5)

	-- a thin dark frame around the bar
	f.border = f:CreateTexture(nil, "BACKGROUND", nil, -1)
	f.border:SetPoint("TOPLEFT", -1, 1)
	f.border:SetPoint("BOTTOMRIGHT", 1, -1)
	f.border:SetColorTexture(0, 0, 0, 0.9)

	f.highlight = f:CreateTexture(nil, "BACKGROUND", nil, -2)
	f.highlight:SetPoint("TOPLEFT", -4, 4)
	f.highlight:SetPoint("BOTTOMRIGHT", 4, -4)
	f.highlight:SetColorTexture(0, 1, 0, 0.6)
	f.highlight:Hide()

	local overlay = CreateFrame("Frame", nil, f)
	overlay:SetAllPoints()
	overlay:SetFrameLevel(f:GetFrameLevel() + 2)
	local ok, fs = pcall(overlay.CreateFontString, overlay, nil, "OVERLAY", "TextStatusBarText")
	if not ok or not fs then fs = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall") end
	fs:SetPoint("CENTER", f, "CENTER", 0, 0)
	f.text = fs

	f.label = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.label:SetPoint("TOP", f, "BOTTOM", 0, -6)
	f.label:SetText("Drag to move  |  right-click to lock")
	f.label:Hide()

	local elapsedTotal = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		elapsedTotal = elapsedTotal + elapsed
		if elapsedTotal < UPDATE_INTERVAL then return end
		elapsedTotal = 0
		ApplyScale()
		UpdateBar()
	end)
	f:Hide()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

-- The bar hides itself while not needed, so its OnUpdate stops too; events
-- bring it back.
local function OnEvent(_, event)
	if event == "PLAYER_ENTERING_WORLD" or event == "UI_SCALE_CHANGED" then
		ApplyScale()
		ApplySize()
		ApplyPosition()
	end
	UpdateBar()
end

function M:Init(settings)
	db = settings
	-- Only called for druids, at PLAYER_LOGIN (see M:Unavailable).
	CreateBar()
	ApplyScale()
	ApplySize()
	ApplyPosition()

	local events = CreateFrame("Frame")
	events:SetScript("OnEvent", OnEvent)
	events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
	events:RegisterUnitEvent("UNIT_MAXPOWER", "player")
	events:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
	events:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:RegisterEvent("UI_SCALE_CHANGED")
	UpdateBar()
end

---------------------------------------------------------------------------
-- Panel options
---------------------------------------------------------------------------

function M:Unavailable()
	local _, class = UnitClass("player")
	if class ~= "DRUID" then return "Druids only: this character is not a druid." end
end

M.options = {
	{ type = "toggle", key = "showInCaster", label = "Also show in caster form",
		tooltip = "In caster form the player frame shows your mana too. Switch this off to show the bar only in forms." },
	{ type = "select", key = "format", label = "Text on the bar",
		values = {
			{ "full",    "100/200 50%" },
			{ "numeric", "100/200" },
			{ "percent", "50%" },
			{ "none",    "No text" },
		} },
	{ type = "range", key = "width", label = "Width", min = 60, max = 250, step = 10, zero = "Same as portrait" },
	{ type = "range", key = "height", label = "Height", min = 6, max = 24, step = 1, zero = "Same as portrait" },
	{ type = "button", label = function() return (f and f.unlocked) and "Lock bar" or "Unlock bar" end,
		tooltip = "Unlocked, the bar stays visible and can be dragged. Right-click it to lock.",
		onClick = function() SetUnlocked(not f.unlocked) end },
	{ type = "button", label = "Reset position",
		tooltip = "Puts the bar back right below the mana bar on your portrait.",
		onClick = function() db.offset = nil; ApplyPosition() end },
}

function M:OnOptionChanged()
	if not f then return end
	ApplySize()
	ApplyPosition()
	UpdateBar()
end
