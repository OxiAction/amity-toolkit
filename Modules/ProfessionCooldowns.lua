--[[
	Amity module: Profession Money Cooldowns
	========================================
	A small movable icon for the profession cooldowns that make real gold:
	Transmute: Arcanite and Legionite, Mooncloth and the Salt Shaker. It glows
	heavily while one of them is ready; its tooltip lists the time left for each
	one this character has.

	When a cooldown ends is stored per character as server time. The game's own
	reading replaces it whenever there is one, but "no cooldown" never clears it:
	right after login, or while cooldowns are secret in combat, the game may
	report nothing although the cooldown is running. A cast also starts the
	cooldown with its usual length, until the game reports the real one.
]]

local _, Amity = ...

local HOUR, DAY     = 3600, 86400
local CHECK_EVERY   = 2 -- seconds
local GCD_LIMIT     = 60 -- cooldowns this short are the global cooldown, not a profession's
local MAX_COOLDOWN  = 8 * DAY -- anything longer is a bad reading
local CLOCK_WRAP    = 2 ^ 32 / 1000 -- start times from before the computer's last boot wrap around
local TEST_DURATION = 8
local FALLBACK_ICON = 134400 -- question mark
local STAR_TEXTURE  = "Interface\\Cooldown\\star4"
local GLOW_TEXTURE  = "Interface\\Buttons\\UI-ActionButton-Border"

-- skillLine / spell: the profession. spellID: the craft (or the item's use
-- effect). icon: an item whose icon is shown. duration: until the game tells.
local ALCHEMY        = { name = "Alchemy",        skillLine = 171, spell = 2259 }
local TAILORING      = { name = "Tailoring",      skillLine = 197, spell = 3908 }
local LEATHERWORKING = { name = "Leatherworking", skillLine = 165, spell = 2108 }
local COOLDOWNS = {
	{ spellID = 17187,   name = "Transmute: Arcanite",  icon = 12360,  duration = 47 * HOUR, profession = ALCHEMY },
	{ spellID = 1317279, name = "Transmute: Legionite", icon = 251290, duration = 47 * HOUR, profession = ALCHEMY },
	{ spellID = 18560,   name = "Mooncloth",            icon = 14342,  duration = 95 * HOUR, profession = TAILORING },
	{ spellID = 19566,   name = "Salt Shaker",          icon = 15846,  duration = 71 * HOUR, profession = LEATHERWORKING,
		itemID = 15846, minSkill = 250 },
}

local M = Amity:RegisterModule("profcooldowns", {
	title        = "Profession Money Cooldowns",
	notes        = "A small icon that glows when a gold-making profession cooldown is ready.",
	description  = "A small icon that glows heavily when one of this character's big gold-making cooldowns is ready: "
		.. "Transmute: Arcanite, Transmute: Legionite, Mooncloth or the Salt Shaker (Refined Deeprock Salt). Hover "
		.. "over it to see how many days and hours each one still needs. The icon only appears on characters that "
		.. "know one of these recipes, or are leatherworkers with a Salt Shaker in their bags or bank. If a recipe "
		.. "is missing, open that profession's window once.",
	offByDefault = true,
	defaults     = {
		size      = 40,
		showTimer = true,
		onlyReady = false,
	},
})

local db     -- AmityDB.profcooldowns
local char   -- db.chars[GUID]: { known = { [spellID] = true }, readyAt = { [spellID] = server time } }
local f      -- the icon, created in Setup
local active = {} -- the entries of COOLDOWNS this character has, in that order

---------------------------------------------------------------------------
-- Reading the game
---------------------------------------------------------------------------

local function IsSecret(v)
	return issecretvalue ~= nil and issecretvalue(v) == true
end

local function Number(v)
	if not IsSecret(v) and type(v) == "number" then return v end
end

-- Calls fn if it exists; nothing when it fails.
local function Try(fn, ...)
	if not fn then return nil end
	local function results(ok, ...)
		if ok then return ... end
	end
	return results(pcall(fn, ...))
end

local function IsTrue(v)
	return not IsSecret(v) and v == true
end

-- The character's skill in a profession, nil without it.
local function ProfessionSkill(profession)
	local localized = Try(C_Spell and C_Spell.GetSpellName or GetSpellInfo, profession.spell)
	local first, second = Try(GetProfessions)
	for _, index in pairs({ first or false, second or false }) do
		if index then
			local name, _, rank, _, _, _, skillLine = Try(GetProfessionInfo, index)
			if skillLine == profession.skillLine or (name and (name == localized or name == profession.name)) then
				return rank or 0
			end
		end
	end
end

local function KnowsRecipe(spellID)
	if char.known[spellID] then return true end
	local info = Try(C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo, spellID)
	local known = IsTrue(Try(IsPlayerSpell, spellID))
		or IsTrue(Try(C_SpellBook and C_SpellBook.IsSpellKnown, spellID))
		or (type(info) == "table" and IsTrue(info.learned))
	if known then char.known[spellID] = true end
	return known
end

local function HasCooldown(cd)
	local skill = ProfessionSkill(cd.profession)
	if not skill then return false end
	if not cd.itemID then return KnowsRecipe(cd.spellID) end
	if skill < cd.minSkill then return false end
	local count = Number(Try(C_Item and C_Item.GetItemCount or GetItemCount, cd.itemID, true)) -- true: with the bank
	return (count or 0) > 0 or (char.readyAt[cd.spellID] or 0) > GetServerTime()
end

-- Seconds left from a start time and duration, nil when that is no profession cooldown.
local function TimeLeft(start, duration)
	start, duration = Number(start), Number(duration)
	if not start or not duration or start == 0 or duration <= GCD_LIMIT or duration > MAX_COOLDOWN then return nil end
	local now = GetTime()
	if start > now + 1 then start = start - CLOCK_WRAP end
	local left = start + duration - now
	if left > 0 and left <= duration + 1 then return left end
end

local function ReadCooldown(cd)
	local left
	if C_Spell and C_Spell.GetSpellCooldown then
		local info = Try(C_Spell.GetSpellCooldown, cd.spellID)
		if not IsSecret(info) and type(info) == "table" then left = TimeLeft(info.startTime, info.duration) end
	else
		left = TimeLeft(Try(GetSpellCooldown, cd.spellID))
	end
	if left then return left end
	if cd.itemID then
		local fn = C_Item and C_Item.GetItemCooldown or C_Container and C_Container.GetItemCooldown or GetItemCooldown
		return TimeLeft(Try(fn, cd.itemID))
	end
	left = Number(Try(C_TradeSkillUI and C_TradeSkillUI.GetRecipeCooldown, cd.spellID))
	if left and left > 0 and left <= MAX_COOLDOWN then return left end
end

local function Scan()
	wipe(active)
	for _, cd in ipairs(COOLDOWNS) do
		if HasCooldown(cd) then
			active[#active + 1] = cd
			local left = ReadCooldown(cd)
			if left then char.readyAt[cd.spellID] = math.floor(GetServerTime() + left + 0.5) end
		end
	end
end

-- Seconds until the cooldown is ready, 0 when it is.
local function SecondsLeft(cd)
	return math.max((char.readyAt[cd.spellID] or 0) - GetServerTime(), 0)
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------

local function Plural(n, unit)
	return n .. " " .. unit .. (n == 1 and "" or "s")
end

local function LongTime(seconds)
	local minutes = math.ceil(seconds / 60)
	local days, hours = math.floor(minutes / 1440), math.floor(minutes % 1440 / 60)
	if days > 0 then return Plural(days, "day") .. " " .. Plural(hours, "hour") end
	if hours > 0 then return Plural(hours, "hour") .. " " .. (minutes % 60) .. " min" end
	return minutes .. " min"
end

local function ShortTime(seconds)
	local minutes = math.ceil(seconds / 60)
	if minutes >= 1440 then return math.floor(minutes / 1440) .. "d " .. math.floor(minutes % 1440 / 60) .. "h" end
	if minutes >= 60 then return math.floor(minutes / 60) .. "h" end
	return minutes .. "m"
end

local function DisplayName(cd)
	local name
	if cd.itemID then
		name = Try(C_Item and C_Item.GetItemNameByID or GetItemInfo, cd.itemID)
	else
		name = Try(C_Spell and C_Spell.GetSpellName or GetSpellInfo, cd.spellID)
	end
	if IsSecret(name) or type(name) ~= "string" or name == "" then return cd.name end
	return name
end

local function ShowTooltip()
	GameTooltip:SetOwner(f, "ANCHOR_RIGHT")
	GameTooltip:SetText("Profession Cooldowns")
	local profession
	for _, cd in ipairs(active) do
		if cd.profession ~= profession then
			profession = cd.profession
			GameTooltip:AddLine(Try(C_Spell and C_Spell.GetSpellName or GetSpellInfo, profession.spell) or profession.name,
				0.25, 0.88, 0.77)
		end
		local left = SecondsLeft(cd)
		if left <= 0 then
			GameTooltip:AddDoubleLine(DisplayName(cd), "READY", 1, 1, 1, 0.1, 1, 0.1)
		else
			GameTooltip:AddDoubleLine(DisplayName(cd), LongTime(left), 1, 1, 1, 1, 0.82, 0)
		end
	end
	if #active == 0 then
		GameTooltip:AddLine("This character has none of the tracked cooldowns.", 0.7, 0.7, 0.7, true)
	end
	GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Icon
---------------------------------------------------------------------------

local function SetGlowing(on)
	f.glowing = on
	f.glow:SetShown(on)
	f.rim:SetShown(on)
	f.star1:SetShown(on)
	f.star2:SetShown(on)
end

local function Refresh()
	if not f then return end
	Scan()

	-- the icon shows the first ready cooldown, else the one that is ready next
	local shown, shownLeft
	local ready = 0
	for _, cd in ipairs(active) do
		local left = SecondsLeft(cd)
		if left <= 0 then ready = ready + 1 end
		if not shown or left < shownLeft then shown, shownLeft = cd, left end
	end

	local testing = f.testUntil ~= nil and GetTime() < f.testUntil
	local glowing = ready > 0 or testing
	if not (f.unlocked or glowing or (shown and not db.onlyReady)) then
		f:Hide()
		return
	end

	local icon = Try(C_Item and C_Item.GetItemIconByID or GetItemIcon, (shown or COOLDOWNS[1]).icon)
	f.icon:SetTexture(icon or FALLBACK_ICON)
	f.icon:SetDesaturated(not glowing)
	f.icon:SetAlpha(glowing and 1 or 0.7)
	f.timer:SetText(not glowing and shown and db.showTimer and ShortTime(shownLeft) or "")
	f.count:SetText(ready > 1 and ready or "")
	SetGlowing(glowing)
	f:Show()
	if GameTooltip:IsOwned(f) then ShowTooltip() end
end

local function ApplySize()
	local size = db.size
	f:SetSize(size, size)
	f.glow:SetSize(size * 2.1, size * 2.1)
	f.star1:SetSize(size * 3, size * 3)
	f.star2:SetSize(size * 2.4, size * 2.4)
	local font, _, flags = f.timer:GetFont()
	if font then f.timer:SetFont(font, math.max(8, math.floor(size * 0.28)), flags) end
end

local function ApplyPosition()
	f:ClearAllPoints()
	if db.pos then
		f:SetPoint(db.pos[1], UIParent, db.pos[2], db.pos[3], db.pos[4])
	else
		f:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
	end
end

-- The tooltip always needs the mouse; clicks only while unlocked, so the
-- locked icon doesn't block clicks on the world behind it.
local function SetUnlocked(on)
	f.unlocked = on
	f:EnableMouse(true)
	if f.SetMouseClickEnabled then f:SetMouseClickEnabled(on) end
	f.border:SetShown(on)
	f.label:SetShown(on)
	Refresh()
	Amity:UpdatePanel()
end

local function Animate(self)
	if not self.glowing then return end
	local now = GetTime()
	local pulse = 0.5 + 0.5 * math.sin(now * 5)
	self.glow:SetAlpha(0.6 + 0.4 * pulse)
	self.rim:SetAlpha(0.5 + 0.5 * pulse)
	self.star1:SetAlpha(0.5 + 0.5 * pulse)
	self.star2:SetAlpha(1 - 0.4 * pulse)
	self.star1:SetRotation(now % (2 * math.pi))
	self.star2:SetRotation(-(now * 1.5) % (2 * math.pi))
end

local function CreateGlowTexture(layer, sublevel, texture, r, g, b)
	local tex = f:CreateTexture(nil, layer, nil, sublevel)
	tex:SetTexture(texture)
	tex:SetBlendMode("ADD")
	tex:SetVertexColor(r, g, b)
	tex:SetPoint("CENTER")
	return tex
end

local function CreateIcon()
	f = CreateFrame("Frame", "AmityProfessionCooldowns", UIParent)
	f:SetFrameStrata("MEDIUM")
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self)
		if self.unlocked then self:StartMoving() end
	end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint()
		db.pos = { point, relPoint, x, y }
	end)
	f:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" and self.unlocked then SetUnlocked(false) end
	end)
	f:SetScript("OnEnter", ShowTooltip)
	f:SetScript("OnLeave", GameTooltip_Hide)
	f:SetScript("OnUpdate", Animate)

	-- two golden stars turning against each other behind the icon
	f.star1 = CreateGlowTexture("BACKGROUND", 1, STAR_TEXTURE, 1, 0.75, 0.1)
	f.star2 = CreateGlowTexture("BACKGROUND", 2, STAR_TEXTURE, 1, 0.95, 0.5)

	f.rim = f:CreateTexture(nil, "BORDER")
	f.rim:SetPoint("TOPLEFT", -3, 3)
	f.rim:SetPoint("BOTTOMRIGHT", 3, -3)
	f.rim:SetColorTexture(1, 0.8, 0.1, 1)

	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetAllPoints()
	f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	f.glow = CreateGlowTexture("OVERLAY", 0, GLOW_TEXTURE, 1, 0.8, 0.1)

	f.timer = f:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	f.timer:SetPoint("BOTTOM", 0, 2)
	f.count = f:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	f.count:SetPoint("BOTTOMRIGHT", -2, 2)

	f.border = f:CreateTexture(nil, "BACKGROUND")
	f.border:SetPoint("TOPLEFT", -6, 6)
	f.border:SetPoint("BOTTOMRIGHT", 6, -6)
	f.border:SetColorTexture(0, 1, 0, 0.6)

	f.label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.label:SetPoint("TOP", f, "BOTTOM", 0, -8)
	f.label:SetText("Drag to move  |  right-click to lock")
	f:Hide()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function OnCast(spellID)
	if IsSecret(spellID) then return end
	for _, cd in ipairs(COOLDOWNS) do
		if cd.spellID == spellID then
			if not cd.itemID then char.known[spellID] = true end
			char.readyAt[spellID] = GetServerTime() + cd.duration
			Refresh()
			return
		end
	end
end

local function Setup()
	local guid = UnitGUID("player")
	db.chars = db.chars or {}
	db.chars[guid] = db.chars[guid] or { known = {}, readyAt = {} }
	char = db.chars[guid]

	CreateIcon()
	ApplySize()
	ApplyPosition()
	SetUnlocked(false)
	C_Timer.NewTicker(CHECK_EVERY, Refresh)
end

function M:Init(settings)
	db = settings
	local events = CreateFrame("Frame")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	events:SetScript("OnEvent", function(self, event, _, _, spellID)
		if event == "PLAYER_ENTERING_WORLD" then
			self:UnregisterEvent("PLAYER_ENTERING_WORLD")
			Setup()
		elseif f then
			OnCast(spellID)
		end
	end)
end

---------------------------------------------------------------------------
-- Panel options
---------------------------------------------------------------------------

M.options = {
	{ type = "range", key = "size", label = "Icon size", min = 20, max = 80, step = 4 },
	{ type = "toggle", key = "showTimer", label = "Show the time left on the icon",
		tooltip = "While nothing is ready, the icon shows how long the next cooldown still needs." },
	{ type = "toggle", key = "onlyReady", label = "Only show the icon when something is ready",
		tooltip = "Hides the icon while all cooldowns are still running." },
	{ type = "button", label = function() return (f and f.unlocked) and "Lock icon" or "Unlock icon" end,
		tooltip = "Unlocked, the icon stays visible and can be dragged. Right-click it to lock.",
		onClick = function() if f then SetUnlocked(not f.unlocked) end end },
	{ type = "button", label = "Test glow",
		tooltip = "Shows the glow for 8 seconds, even if nothing is ready.",
		onClick = function()
			if not f then return end
			f.testUntil = GetTime() + TEST_DURATION
			Refresh()
		end },
	{ type = "button", label = "Reset position",
		onClick = function()
			db.pos = nil
			if f then ApplyPosition() end
		end },
}

function M:OnOptionChanged()
	if not f then return end
	ApplySize()
	Refresh()
end
