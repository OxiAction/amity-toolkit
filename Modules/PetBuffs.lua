--[[
	Amity module: Pet Buffs Tracker
	===============================
	The raid-style pet frames ("Display Pets" in the raid frame options) show no
	buffs at all. This module puts small icons with a duration swipe and countdown
	on them for the spells in a list you build in the panel (e.g. Rejuvenation),
	like the buffs on party members. Optionally also on the pet frame next to your
	portrait and the party pet frames.

	Frames: CompactUnitFrame_SetUnit is hooked (hooksecurefunc, runs after
	Blizzard's code) to learn which compact frames show a pet unit. Which frame
	shows which unit lives in our own weak table; nothing is written into
	Blizzard's frames. The icon holders are our own child frames that take no
	mouse, so clicking (and click-casting on) the pet frame still works.

	WoW Forever: in combat aura data can be secret, which tainted code must not
	compare. So spells are recognised by name while the auras are readable and
	remembered by their aura instance ID. A tracked spell that lands while the
	auras are secret is recognised by your own cast: a tracked spell cast by you
	just before a new aura of yours shows up on a pet. Icons and durations are
	only handed to widgets (SetTexture, the cooldown swipe), which accept secret
	values.
]]

local _, Amity = ...

local MAX_AURAS    = 40
local CAST_WINDOW  = 1.0 -- seconds between your cast and the aura showing up on the pet
local FALLBACK_ICON = 134400 -- question mark
local CLASSIC_PET_FRAMES = { -- the non raid-style pet frames and their units
	{ "PetFrame", "pet" },
}
for i = 1, 4 do
	CLASSIC_PET_FRAMES[#CLASSIC_PET_FRAMES + 1] = { "PartyMemberFrame" .. i .. "PetFrame", "partypet" .. i }
end

local PET_UNITS = { pet = true }
for i = 1, 4 do PET_UNITS["partypet" .. i] = true end
for i = 1, 40 do PET_UNITS["raidpet" .. i] = true end

local M = Amity:RegisterModule("petbuffs", {
	title       = "Pet Buffs Tracker",
	notes       = "Shows the buffs you pick (e.g. Rejuvenation) with their duration on the pet frames.",
	description = "The raid-style pet frames don't show buffs. Add spells by name below, e.g. Rejuvenation or "
		.. "Renew, and their icon appears on the pet's frame with a duration swipe and countdown, like on party "
		.. "members. Turn on \"Display Pets\" in the raid frame options to see pets in your raid-style frames.",
	defaults    = {
		onlyMine      = true,
		showTimer     = true,
		size          = 14,
		classicFrames = true,
		-- spells: list of spell names (or IDs as text), created in Init
	},
})

local db       -- AmityDB.petbuffs
local tracked  = {} -- { key = lowercase name, id = number|nil, name = display name, icon, order }
local byKey    = {} -- lowercase name or spell ID -> tracked entry
local known    = {} -- unit -> { [auraInstanceID] = { entry = tracked entry, icon = texture } }
local frames   = setmetatable({}, { __mode = "k" }) -- Blizzard frame -> { unit, kind }
local holders  = setmetatable({}, { __mode = "k" }) -- Blizzard frame -> our icon holder
local lastCast -- { entry, icon, time } of your last tracked cast
local seen     = {} -- unit -> { [auraInstanceID] = true } of every buff at the last scan
local pending  = {} -- new secret buffs of yours, waiting for the cast that explains them: { unit, id, time }

local function IsSecret(v)
	return issecretvalue ~= nil and issecretvalue(v) == true
end

---------------------------------------------------------------------------
-- Spells
---------------------------------------------------------------------------

local function SpellInfo(nameOrID)
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, nameOrID)
		if ok and type(info) == "table" and not IsSecret(info.name) then
			return info.name, info.iconID, info.spellID
		end
	elseif GetSpellInfo then
		local ok, name, _, icon, _, _, _, id = pcall(GetSpellInfo, nameOrID)
		if ok and name and not IsSecret(name) then return name, icon, id end
	end
end

local function SpellTexture(spellID)
	local fn = (C_Spell and C_Spell.GetSpellTexture) or GetSpellTexture
	if not fn then return nil end
	local ok, tex = pcall(fn, spellID)
	if ok and not IsSecret(tex) then return tex end
end

-- The list entry as shown in the panel: the client's spell name and icon when it knows the spell.
local function Describe(text)
	local id = tonumber(text)
	local name, icon = SpellInfo(id or text)
	return name or text, icon or FALLBACK_ICON, id
end

local function RebuildTracked()
	wipe(tracked)
	wipe(byKey)
	for i, text in ipairs(db.spells) do
		local name, icon, id = Describe(text)
		local entry = { name = name, icon = icon, id = id, order = i }
		tracked[i] = entry
		byKey[id or name:lower()] = entry
	end
	-- buffs found before point at the new entries; those of removed spells are forgotten
	for _, list in pairs(known) do
		for auraID, info in pairs(list) do
			local old = info.entry
			local entry = old and (byKey[old.id or old.name:lower()])
			if entry then info.entry = entry else list[auraID] = nil end
		end
	end
end

-- The tracked entry for an aura with readable spellID and name, or nil.
local function Match(spellID, name)
	return (spellID and byKey[spellID]) or (type(name) == "string" and byKey[name:lower()]) or nil
end

---------------------------------------------------------------------------
-- Auras
---------------------------------------------------------------------------

local function AuraByID(unit, id)
	if not (C_UnitAuras and C_UnitAuras.GetAuraDataByAuraInstanceID) then return nil end
	local ok, aura = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, id)
	if ok then return aura end
end

-- true / false when the game tells whether the aura is a buff you cast, nil when it won't.
local function IsMine(unit, id, aura)
	if C_UnitAuras and C_UnitAuras.IsAuraFilteredOutByInstanceID then
		local ok, out = pcall(C_UnitAuras.IsAuraFilteredOutByInstanceID, unit, id, "HELPFUL|PLAYER")
		if ok and not IsSecret(out) and type(out) == "boolean" then return not out end
	end
	if IsSecret(aura) then return nil end
	local source = aura.sourceUnit
	if source ~= nil and not IsSecret(source) then
		local ok, same = pcall(UnitIsUnit, source, "player")
		if ok and not IsSecret(same) then return same == true end
	end
	local fromPlayer = aura.isFromPlayerOrPlayerPet
	if fromPlayer ~= nil and not IsSecret(fromPlayer) then return fromPlayer == true end
	return nil
end

-- Puts the aura into out[id] if it is a tracked spell.
-- fresh: the aura was not on the unit at the last scan, so it may belong to a cast of yours.
local function Consider(unit, id, aura, fresh, out)
	local spellID, name
	if not IsSecret(aura) then spellID, name = aura.spellId, aura.name end
	if spellID == nil or IsSecret(spellID) or IsSecret(name) then
		-- secret: a new buff of yours that shows up right around a tracked cast of yours is that spell
		if fresh and IsMine(unit, id, aura) ~= false then
			local now = GetTime()
			if lastCast and now - lastCast.time <= CAST_WINDOW then
				out[id] = { entry = lastCast.entry, icon = lastCast.icon }
			else
				pending[#pending + 1] = { unit = unit, id = id, time = now } -- the cast event may come next
			end
		end
		return
	end
	local entry = Match(spellID, name)
	if not entry then return end
	if db.onlyMine and IsMine(unit, id, aura) == false then return end
	local icon = aura.icon
	if icon == nil or IsSecret(icon) then icon = SpellTexture(spellID) or entry.icon end
	out[id] = { entry = entry, icon = icon, readable = true }
end

-- The unit's buffs as a list of { id, aura }, and whether the list is complete.
-- The aura tables (or their fields) may be secret; the instance IDs usually are not.
local function ListAuras(unit)
	local list = {}
	if C_UnitAuras and C_UnitAuras.GetUnitAuraInstanceIDs then
		local ok, ids = pcall(C_UnitAuras.GetUnitAuraInstanceIDs, unit, "HELPFUL")
		if ok and type(ids) == "table" and not IsSecret(ids) then
			local complete = true
			for _, id in ipairs(ids) do
				if IsSecret(id) then
					complete = false
				else
					local aura = AuraByID(unit, id)
					if aura then list[#list + 1] = { id = id, aura = aura } end
				end
			end
			return list, complete
		end
	end
	if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return list, false end
	for i = 1, MAX_AURAS do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
		if not ok or IsSecret(aura) then return list, false end
		if not aura then break end
		local id = aura.auraInstanceID
		if id == nil or IsSecret(id) then return list, false end
		list[#list + 1] = { id = id, aura = aura }
	end
	return list, true
end

-- Reads the unit's buffs. Tracked buffs found before stay known by their
-- instance ID; buffs that are new since the last scan may be matched to a cast.
local function Scan(unit)
	local old = known[unit] or {}
	local new = {}
	known[unit] = new
	local ok, exists = pcall(UnitExists, unit)
	if not ok or IsSecret(exists) or not exists then
		seen[unit] = nil
		return
	end
	local first = seen[unit] == nil
	local before = seen[unit] or {}
	local now = {}
	local list, complete = ListAuras(unit)
	for _, a in ipairs(list) do
		now[a.id] = true
		if old[a.id] then
			new[a.id] = old[a.id]
		else
			Consider(unit, a.id, a.aura, not first and not before[a.id], new)
		end
	end
	if not complete then
		-- some buffs couldn't be listed: keep what we knew while it is still there
		for id, info in pairs(old) do
			if new[id] == nil and AuraByID(unit, id) then new[id] = info end
		end
		for id in pairs(before) do now[id] = true end
	end
	seen[unit] = now
end

---------------------------------------------------------------------------
-- Icons
---------------------------------------------------------------------------

local function StyleIcon(button)
	local size = db.size
	button:SetSize(size, size)
	button.cd:SetHideCountdownNumbers(not db.showTimer)
	local fs = button.cd.GetCountdownFontString and button.cd:GetCountdownFontString()
	if fs then
		local font = (STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF")
		fs:SetFont(font, math.max(7, math.floor(size * 0.6)), "OUTLINE")
	end
end

local function CreateIcon(holder)
	local button = CreateFrame("Frame", nil, holder)
	button:EnableMouse(false)
	button.tex = button:CreateTexture(nil, "ARTWORK")
	button.tex:SetAllPoints()
	button.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	button.border = button:CreateTexture(nil, "BACKGROUND")
	button.border:SetPoint("TOPLEFT", -1, 1)
	button.border:SetPoint("BOTTOMRIGHT", 1, -1)
	button.border:SetColorTexture(0, 0, 0, 0.8)
	button.cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	button.cd:SetAllPoints()
	button.cd:SetReverse(true)
	button.cd:SetDrawEdge(false)
	button.cd:EnableMouse(false)
	StyleIcon(button)
	return button
end

local function GetHolder(frame)
	local holder = holders[frame]
	if not holder then
		holder = CreateFrame("Frame", nil, frame)
		holder:EnableMouse(false)
		holder:SetSize(1, 1)
		holder.icons = {}
		holders[frame] = holder
	end
	holder:SetFrameLevel(frame:GetFrameLevel() + 5)
	return holder
end

local function SetIconCooldown(cd, unit, id, aura)
	if C_UnitAuras and C_UnitAuras.GetAuraDuration and cd.SetCooldownFromDurationObject then
		local ok, duration = pcall(C_UnitAuras.GetAuraDuration, unit, id)
		if ok and duration and pcall(cd.SetCooldownFromDurationObject, cd, duration) then return end
	end
	if IsSecret(aura) then cd:Clear() return end
	local length, expires = aura.duration, aura.expirationTime
	if cd.SetCooldownFromExpirationTime and pcall(cd.SetCooldownFromExpirationTime, cd, expires, length) then return end
	if not IsSecret(length) and not IsSecret(expires) and type(length) == "number" and length > 0 then
		cd:SetCooldown(expires - length, length)
	else
		cd:Clear()
	end
end

-- Sorted list of { id, info, aura } for the unit's tracked buffs that are still up.
local function ActiveBuffs(unit)
	local list = {}
	for id, info in pairs(known[unit] or {}) do
		local aura = AuraByID(unit, id)
		if aura then
			list[#list + 1] = { id = id, info = info, aura = aura }
		else
			known[unit][id] = nil
		end
	end
	table.sort(list, function(a, b) return a.info.entry.order < b.info.entry.order end)
	return list
end

local function HideHolder(frame)
	local holder = holders[frame]
	if holder then holder:Hide() end
end

local function RenderFrame(frame, buffs)
	local spec = frames[frame]
	local holder = GetHolder(frame)
	local size, gap = db.size, 2
	local count = #buffs
	if spec.kind == "compact" then
		-- inside the bar, from the right edge; never more than fit
		local width = frame:GetWidth() or 0
		count = math.min(count, math.max(0, math.floor((width - 4 + gap) / (size + gap))))
	end
	for i = 1, math.max(count, #holder.icons) do
		local button = holder.icons[i]
		if i <= count then
			if not button then
				button = CreateIcon(holder)
				holder.icons[i] = button
			end
			local buff = buffs[i]
			button:ClearAllPoints()
			if spec.kind == "compact" then
				button:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2 - (i - 1) * (size + gap), 2)
			else
				button:SetPoint("LEFT", frame, "RIGHT", 2 + (i - 1) * (size + gap), 0)
			end
			-- the icon read from the buff itself, or the texture of the spell you cast
			button.tex:SetTexture(buff.info.icon or FALLBACK_ICON)
			SetIconCooldown(button.cd, spec.unit, buff.id, buff.aura)
			button:Show()
		elseif button then
			button:Hide()
		end
	end
	holder:SetShown(count > 0)
end

local function Render(unit)
	local buffs
	for frame, spec in pairs(frames) do
		if spec.unit == unit then
			if spec.kind == "classic" and not db.classicFrames then
				HideHolder(frame)
			else
				buffs = buffs or ActiveBuffs(unit)
				RenderFrame(frame, buffs)
			end
		end
	end
end

local function RenderAll()
	local seen = {}
	for _, spec in pairs(frames) do
		if not seen[spec.unit] then
			seen[spec.unit] = true
			Render(spec.unit)
		end
	end
end

local function RestyleAll()
	for _, holder in pairs(holders) do
		for _, button in ipairs(holder.icons) do StyleIcon(button) end
	end
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function Watch(frame, unit, kind)
	if type(unit) ~= "string" or not PET_UNITS[unit] then
		frames[frame] = nil
		HideHolder(frame)
		return
	end
	frames[frame] = { unit = unit, kind = kind }
	if not known[unit] then Scan(unit) end
	Render(unit)
end

local function OnSetUnit(frame, unit)
	if not db or IsSecret(unit) then return end
	Watch(frame, unit, "compact")
end

-- Frames that got their unit before our hook was in place.
local function FindFrames()
	for _, spec in ipairs(CLASSIC_PET_FRAMES) do
		local frame = _G[spec[1]]
		if frame then Watch(frame, spec[2], "classic") end
	end
	-- newer party frames keep their pet frame on the member frame
	if PartyFrame and PartyFrame.MemberFrame1 then
		for i = 1, 4 do
			local member = PartyFrame["MemberFrame" .. i]
			if member and member.PetFrame then Watch(member.PetFrame, "partypet" .. i, "classic") end
		end
	end
	for i = 1, 5 do
		local frame = _G["CompactPartyFramePet" .. i]
		if frame and frame.unit then Watch(frame, frame.unit, "compact") end
	end
	for i = 1, 80 do
		local frame = _G["CompactRaidFrame" .. i]
		if frame and frame.unit then Watch(frame, frame.unit, "compact") end
	end
end

local function RescanAll()
	for unit in pairs(known) do Scan(unit) end
	RenderAll()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function OnCast(spellID)
	if spellID == nil or IsSecret(spellID) then return end
	local name = SpellInfo(spellID)
	local entry = byKey[spellID] or (name and byKey[name:lower()])
	if not entry then return end
	local now = GetTime()
	lastCast = { entry = entry, icon = SpellTexture(spellID) or entry.icon, time = now }
	-- buffs that showed up just before the cast event
	for _, p in ipairs(pending) do
		if now - p.time <= CAST_WINDOW and known[p.unit] and AuraByID(p.unit, p.id) then
			known[p.unit][p.id] = { entry = entry, icon = lastCast.icon }
			Render(p.unit)
		end
	end
	wipe(pending)
end

-- The pet unit that belongs to the owner unit of a UNIT_PET event.
local function PetOf(owner)
	if owner == "player" then return "pet" end
	local kind, n = tostring(owner):match("^(%a+)(%d+)$")
	if kind == "party" or kind == "raid" then return kind .. "pet" .. n end
end

local function OnEvent(_, event, arg1, arg2, arg3)
	if event == "UNIT_AURA" then
		-- the update info (arg2) can be secret, so the buffs are read again
		if not PET_UNITS[arg1] then return end
		Scan(arg1)
		Render(arg1)
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		OnCast(arg3)
	elseif event == "UNIT_PET" then
		-- another pet behind the same unit: start over
		local unit = PetOf(arg1)
		if unit then
			known[unit] = nil
			seen[unit] = nil
			Scan(unit)
			Render(unit)
		end
	elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_REGEN_ENABLED" then
		RescanAll() -- after combat the buffs are readable again
	elseif event == "PLAYER_ENTERING_WORLD" then
		RebuildTracked() -- spell names are known now
		FindFrames()
		RescanAll()
	end
end

function M:Init(settings)
	db = settings
	if type(db.spells) ~= "table" then db.spells = {} end
	RebuildTracked()

	if CompactUnitFrame_SetUnit then hooksecurefunc("CompactUnitFrame_SetUnit", OnSetUnit) end

	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", OnEvent)
	f:RegisterEvent("UNIT_AURA")
	f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	f:RegisterEvent("UNIT_PET")
	f:RegisterEvent("GROUP_ROSTER_UPDATE")
	f:RegisterEvent("PLAYER_REGEN_ENABLED")
	f:RegisterEvent("PLAYER_ENTERING_WORLD")
end

---------------------------------------------------------------------------
-- Panel options
---------------------------------------------------------------------------

local function AddSpell(text)
	text = strtrim(text or "")
	if text == "" then return false, "Type a spell name first." end
	local name = Describe(text)
	for _, existing in ipairs(db.spells) do
		if Describe(existing):lower() == name:lower() then return false, name .. " is already in the list." end
	end
	-- store the client's spelling when it knows the spell, so the list reads nicely
	db.spells[#db.spells + 1] = tonumber(text) and text or name
	return true
end

M.options = {
	{ type = "spelllist", label = "Spells to show on pet frames",
		tooltip = "Type a spell name (or spell ID) and press Enter or Add.",
		list = function()
			local rows = {}
			for i, text in ipairs(db and db.spells or {}) do
				local name, icon = Describe(text)
				rows[i] = { text = name, icon = icon }
			end
			return rows
		end,
		add = function(module, text)
			local ok, err = AddSpell(text)
			if ok then module:OnOptionChanged("spells") end
			return ok, err
		end,
		remove = function(module, index)
			table.remove(db.spells, index)
			module:OnOptionChanged("spells")
		end },
	{ type = "toggle", key = "onlyMine", label = "Only buffs I cast",
		tooltip = "Hide the listed buffs when someone else cast them on the pet." },
	{ type = "toggle", key = "showTimer", label = "Show the seconds left on the icons" },
	{ type = "range", key = "size", label = "Icon size", min = 10, max = 24, step = 1 },
	{ type = "toggle", key = "classicFrames", label = "Also on the pet frame by your portrait and the party pet frames",
		tooltip = "Icons appear to the right of those frames." },
}

function M:OnOptionChanged(key)
	if not db then return end
	if key == "onlyMine" or key == nil then
		-- buffs read by name are checked again; those matched to a cast stay
		for _, list in pairs(known) do
			for auraID, info in pairs(list) do
				if info.readable then list[auraID] = nil end
			end
		end
	end
	if key == "spells" or key == "onlyMine" or key == nil then
		RebuildTracked()
		RescanAll()
	end
	RestyleAll()
	RenderAll()
end
