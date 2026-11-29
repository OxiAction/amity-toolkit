--[[
	Amity module: LFG Role Filter
	=============================
	Adds three toggle buttons (Tank / Healer / DPS) to the "Browse" tab of the
	Looking For Group window on WoW Forever and filters the result list by
	role. Pick one or more roles; with none picked the list is untouched.

	What a selected role matches
	----------------------------
	* Solo players ("Looking for group" listings): the player can fill that role.
	* Groups ("Looking for more" listings): the group still needs that role
	  (default), or, with the "already has" group mode, the group has that role.
	* Your own listing is always shown.
	Several selected roles are OR-ed: a result is kept if any of them match.

	How it hooks in (WoW Forever uses Blizzard_GroupFinder_VanillaStyle)
	--------------------------------------------------------------------
	UpdateResultList fetches the result IDs, sorts them with the global
	LFGBrowseUtil_SortSearchResults(results), then UpdateResults builds the
	scroll list from that same table. We hooksecurefunc the sort and remove
	the non-matching IDs from the table in place.

	Secret values: while the game restricts addons (e.g. in combat), listing
	fields are secret. The IDs we move with table.remove are tainted, so
	Blizzard's list code runs tainted afterwards, and tainted code may not
	test a secret value: the list errors and stays empty. So before touching
	the table we probe the listing data, and while it is secret the filter
	steps aside and the list shows everything ("paused" on the counter).
	A listing whose role data can't be read is always kept.
]]

local _, Amity = ...
local BLIZZ_ADDON = "Blizzard_GroupFinder_VanillaStyle"

local defaults = {
	tank   = false,
	healer = false,
	dps    = false,
	mode   = "needs", -- for groups: "needs" = has an open slot for the role, "has" = already has that role
}

local M = Amity:RegisterModule("lfgfilter", {
	title       = "LFG Role Filter",
	notes       = "Adds Tank / Healer / DPS filter buttons to the Looking For Group browse list.",
	description = "Adds Tank / Healer / DPS buttons to the Looking For Group browse list. Solo players "
		.. "are matched by the roles they can fill, groups by the roles they still need (or already "
		.. "have). Several roles show anyone matching any of them; your own listing is always shown.",
	defaults    = defaults,
})

local db -- AmityDB.lfgfilter

local ROLES = {
	{ key = "tank",   countKey = "TANK",    atlas = "groupfinder-icon-role-large-tank", label = TANK    or "Tank"   },
	{ key = "healer", countKey = "HEALER",  atlas = "groupfinder-icon-role-large-heal", label = HEALER  or "Healer" },
	{ key = "dps",    countKey = "DAMAGER", atlas = "groupfinder-icon-role-large-dps",  label = DAMAGER or "Damage" },
}

local BUTTON_SIZE = 26
local BUTTON_GAP  = 6

local function AnyRoleSelected()
	return db and (db.tank or db.healer or db.dps) or false
end

local function IsSecret(v)
	return issecretvalue ~= nil and issecretvalue(v) == true
end

-------------------------------------------------------------------------------
-- Matching: every function returns true / false, or nil when the data it
-- needs is secret or missing (unknown).
-------------------------------------------------------------------------------

-- Reads t[k], nil if the table or the value is secret.
local function Get(t, k)
	if t == nil or IsSecret(t) then return nil end
	local v = t[k]
	if IsSecret(v) then return nil end
	return v
end

-- Solo listing: can this player fill the role?
local function SoloHasRole(resultID, counts, role)
	local flag = Get(counts, "LEADER_ROLE_" .. role.countKey)
	if flag ~= nil then
		return flag == true
	end
	-- Older shape: roles live on the member info.
	local info = C_LFGList.GetSearchResultPlayerInfo(resultID, 1)
	local lfgRoles = Get(info, "lfgRoles")
	local v = Get(lfgRoles, role.key)
	if v == nil then return nil end
	return v == true
end

-- Group listing: does the group need (or have) the role?
local function GroupMatchesRole(counts, role)
	local key = db.mode == "has" and role.countKey or (role.countKey .. "_REMAINING")
	local n = Get(counts, key)
	if type(n) ~= "number" then return nil end
	return n > 0
end

local function DoResultMatches(resultID)
	if not resultID then return nil end
	local info = C_LFGList.GetSearchResultInfo(resultID)
	if not info then return nil end
	if Get(info, "hasSelf") == true then return true end
	local numMembers = Get(info, "numMembers")
	if type(numMembers) ~= "number" then return nil end
	local counts = C_LFGList.GetSearchResultMemberCounts(resultID)
	local unknown = false
	for _, role in ipairs(ROLES) do
		if db[role.key] then
			local m
			if numMembers == 1 then
				m = SoloHasRole(resultID, counts, role)
			else
				m = GroupMatchesRole(counts, role)
			end
			if m == true then return true end
			if m == nil then unknown = true end
		end
	end
	if unknown then return nil end
	return false
end

local function ResultMatches(resultID)
	local ok, m = pcall(DoResultMatches, resultID)
	if not ok then return nil end
	return m
end

-------------------------------------------------------------------------------
-- The filter hook
-------------------------------------------------------------------------------

-- True when listing data is secret right now (or can't be checked). Blizzard
-- tests these fields on every row, so a table we touched would break it.
local function DoDataIsSecret(resultID)
	local info = C_LFGList.GetSearchResultInfo(resultID)
	if info == nil then return false end
	if IsSecret(info) or IsSecret(info.hasSelf) or IsSecret(info.numMembers)
		or IsSecret(info.isDelisted) then
		return true
	end
	local counts = C_LFGList.GetSearchResultMemberCounts(resultID)
	return counts ~= nil and (IsSecret(counts) or IsSecret(counts.TANK_REMAINING))
end

local function DataIsSecret(results)
	if #results == 0 then return false end
	local ok, secret = pcall(DoDataIsSecret, results[1])
	return not ok or secret
end

local lastTotal, lastShown, paused = 0, 0, false

-- Runs right after Blizzard's sort, on the very table the list is built from.
local function DoFilterResults(results)
	if type(results) ~= "table" then return end
	lastTotal, lastShown, paused = #results, #results, false
	if not AnyRoleSelected() then return end
	if DataIsSecret(results) then
		paused = true
		return
	end
	for i = #results, 1, -1 do
		if ResultMatches(results[i]) == false then
			table.remove(results, i)
		end
	end
	lastShown = #results
end

-- An error in a hooksecurefunc callback propagates into Blizzard's caller.
local function FilterResults(results)
	pcall(DoFilterResults, results)
end

-------------------------------------------------------------------------------
-- UI
-------------------------------------------------------------------------------

local ui -- { bar, buttons = {}, count, noMatch }

local function RoleTooltip(button)
	local role = button.role
	GameTooltip:SetOwner(button, "ANCHOR_TOP")
	GameTooltip:SetText(role.label, 1, 1, 1)
	GameTooltip:AddLine("Solo players who can play this role.", nil, nil, nil, true)
	if db.mode == "has" then
		GameTooltip:AddLine("Groups that already have this role.", nil, nil, nil, true)
	else
		GameTooltip:AddLine("Groups that still need this role.", nil, nil, nil, true)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Click to toggle. Several roles = any of them.", 0.7, 0.7, 0.7, true)
	GameTooltip:Show()
end

local function UpdateButtonLook(button)
	local on = button:GetChecked()
	button.Icon:SetDesaturated(not on)
	button.Icon:SetAlpha(on and 1 or 0.4)
end

local function UpdateLabels()
	if not ui then return end
	local frame = LFGBrowseFrame
	local filtering = AnyRoleSelected()
	if not filtering or frame.searching then
		ui.count:Hide()
		ui.noMatch:Hide()
		return
	end
	if paused then
		ui.count:SetText("filter paused")
	else
		ui.count:SetFormattedText("%d / %d", lastShown, lastTotal)
	end
	ui.count:Show()
	ui.noMatch:SetShown(not paused and lastShown == 0 and lastTotal > 0 and not frame.searchFailed)
end

-- Rebuilds Blizzard's list so the filter re-runs. That rebuild runs from our
-- code (tainted), so skip it while listing data is secret.
local function Refresh()
	local frame = LFGBrowseFrame
	if not (frame and frame:IsShown() and frame.UpdateResultList) then return end
	local results = frame.results
	if type(results) == "table" and DataIsSecret(results) then
		paused = true
		pcall(UpdateLabels)
		return
	end
	frame:UpdateResultList()
end

local function OnRoleClick(button)
	db[button.role.key] = button:GetChecked() and true or false
	UpdateButtonLook(button)
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	Refresh()
	Amity:UpdatePanel()
end

local function CreateUI()
	if ui then return end
	local parent = LFGBrowseFrame
	if not parent then return end

	local bar = CreateFrame("Frame", "AmityLFGRoleFilterBar", parent)
	local width = #ROLES * BUTTON_SIZE + (#ROLES - 1) * BUTTON_GAP
	bar:SetSize(width, BUTTON_SIZE)
	-- Bottom row, centred between "Send Message" and "Invite".
	bar:SetPoint("BOTTOM", parent, "BOTTOM", 0, 17)

	ui = { bar = bar, buttons = {} }

	for i, role in ipairs(ROLES) do
		local b = CreateFrame("CheckButton", "AmityLFGRoleFilterButton" .. role.countKey, bar)
		b:SetSize(BUTTON_SIZE, BUTTON_SIZE)
		b:SetPoint("LEFT", bar, "LEFT", (i - 1) * (BUTTON_SIZE + BUTTON_GAP), 0)
		b.role = role

		b.Icon = b:CreateTexture(nil, "ARTWORK")
		b.Icon:SetAllPoints(b)
		b.Icon:SetAtlas(role.atlas, false)

		b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
		-- SetCheckedTexture takes no blend mode: passing a file draws its black
		-- background over the icon. Build the glow as an additive texture instead.
		local checked = b:CreateTexture(nil, "OVERLAY")
		checked:SetAllPoints(b)
		checked:SetTexture("Interface\\Buttons\\CheckButtonHilight")
		checked:SetBlendMode("ADD")
		b:SetCheckedTexture(checked)

		b:SetChecked(db[role.key] and true or false)
		UpdateButtonLook(b)

		b:SetScript("OnClick", OnRoleClick)
		b:SetScript("OnEnter", RoleTooltip)
		b:SetScript("OnLeave", GameTooltip_Hide)

		ui.buttons[i] = b
	end

	-- "shown / total" just above the buttons
	ui.count = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	ui.count:SetPoint("BOTTOM", bar, "TOP", 0, 1)
	ui.count:Hide()

	-- Message in the list area when the filter hides everything
	ui.noMatch = parent:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	ui.noMatch:SetWidth(240)
	ui.noMatch:SetPoint("TOP", parent.BackgroundArt or parent, "TOP", 0, -40)
	ui.noMatch:SetText("No listings match the selected roles")
	ui.noMatch:Hide()

	-- Keep the labels in step with every list rebuild (hooksecurefunc on the
	-- frame's own method; Mixin copied it onto the frame table).
	if rawget(parent, "UpdateResults") then
		hooksecurefunc(parent, "UpdateResults", function() pcall(UpdateLabels) end)
	end
end

-------------------------------------------------------------------------------
-- Setup
-------------------------------------------------------------------------------

local hooked = false

local function IsBlizzAddonLoaded()
	if C_AddOns and C_AddOns.IsAddOnLoaded then
		return C_AddOns.IsAddOnLoaded(BLIZZ_ADDON)
	elseif IsAddOnLoaded then
		return IsAddOnLoaded(BLIZZ_ADDON)
	end
	return false
end

local function TrySetup()
	if hooked then return end
	if not IsBlizzAddonLoaded() or not LFGBrowseFrame then return end
	if type(LFGBrowseUtil_SortSearchResults) ~= "function" then return end
	hooksecurefunc("LFGBrowseUtil_SortSearchResults", FilterResults)
	CreateUI()
	hooked = true
end

-------------------------------------------------------------------------------
-- Panel options
-------------------------------------------------------------------------------

local function SyncButtons()
	if not ui then return end
	for _, b in ipairs(ui.buttons) do
		b:SetChecked(db[b.role.key] and true or false)
		UpdateButtonLook(b)
	end
end

M.options = {
	{ type = "header", label = "Show listings for these roles" },
	{ type = "toggle", key = "tank",   label = ROLES[1].label },
	{ type = "toggle", key = "healer", label = ROLES[2].label },
	{ type = "toggle", key = "dps",    label = ROLES[3].label },
	{ type = "select", key = "mode", label = "Which groups count as a match?",
		tooltip = "Solo players always match by the roles they can play.",
		values = {
			{ "needs", "Groups that are still looking for the role" },
			{ "has",   "Groups that already have a player in the role" },
		} },
	{ type = "button", label = "Clear role filters",
		onClick = function() db.tank, db.healer, db.dps = false, false, false; M:OnOptionChanged() end },
}

function M:OnOptionChanged()
	SyncButtons()
	Refresh()
end

-------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------

function M:Init(settings)
	db = settings

	local frame = CreateFrame("Frame")
	frame:RegisterEvent("ADDON_LOADED")
	frame:RegisterEvent("PLAYER_LOGIN")
	frame:SetScript("OnEvent", function(self, event, arg1)
		-- PLAYER_LOGIN: in case the group finder was already loaded before us
		if (event == "ADDON_LOADED" and arg1 == BLIZZ_ADDON) or event == "PLAYER_LOGIN" then
			TrySetup()
		end
	end)
	TrySetup()
end
