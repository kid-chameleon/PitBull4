
local PitBull4 = _G.PitBull4
local L = PitBull4.L

local PitBull4_CombatFader = PitBull4:NewModule("CombatFader")

PitBull4_CombatFader:SetModuleType("fader")
PitBull4_CombatFader:SetName(L["Combat fader"])
PitBull4_CombatFader:SetDescription(L["Make the unit frame fade if out of combat."])
PitBull4_CombatFader:SetDefaults({
	enabled = false,
	hurt_opacity = 0.75,
	in_combat_opacity = 1,
	out_of_combat_opacity = 0.25,
	target_opacity = 0.75,
	-- whether the target-selected and hurt states apply; one switched off is
	-- skipped, so the next state in line decides the opacity
	target_enabled = true,
	hurt_enabled = true,
})

-- The player's situation, shared by every layout. Which opacity it maps to
-- depends on the layout, since each one can switch states off: in combat
-- comes first, then a target selected, then hurt, then out of combat.
local in_combat = false
local has_target = false
local hurt = false

-- Secret values (WoW: Forever): whether the player is missing health or power
-- cannot be decided here, so hurt stays nil and the engine evaluates a step
-- curve against the player's health instead (see :GetSecretAlpha). The power
-- condition is dropped.
local has_secrets = PitBull4.has_secrets
local issecretvalue = _G.issecretvalue or function() return false end

local timerFrame = CreateFrame("Frame")
timerFrame:Hide()

timerFrame:SetScript("OnUpdate", function(self)
	self:Hide()

	PitBull4_CombatFader:RecalculateState()
	PitBull4_CombatFader:UpdateAll()
end)

function PitBull4_CombatFader:OnEnable()
	self:RegisterEvent("PLAYER_REGEN_ENABLED")
	self:RegisterEvent("PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED")
	self:RegisterEvent("PLAYER_TARGET_CHANGED", "PLAYER_REGEN_ENABLED")
	self:RegisterUnitEvent("UNIT_HEALTH", nil, "player")
	self:RegisterUnitEvent("UNIT_POWER_UPDATE", "UNIT_HEALTH", "player")
	self:RegisterUnitEvent("UNIT_DISPLAYPOWER", "UNIT_HEALTH", "player")

	self:RecalculateState()
	timerFrame:Show()
end

local power_check
do
	local function not_full()
		return UnitPower("player") < UnitPowerMax("player")
	end
	local function not_empty()
		return UnitPower("player") > 0
	end
	local function lunar_not_empty()
		if IsPlayerSpell(202430) then -- Nature's Balance
			local power = UnitPower("player")
			return power < 50 or power > 51
		end
		return UnitPower("player") > 0
	end
	power_check = {
		MANA = not_full,
		RAGE = not_empty,
		FOCUS = not_full,
		ENERGY = not_full,
		RUNIC_POWER = not_empty,
		LUNAR_POWER = lunar_not_empty,
		MAELSTROM = not_empty,
		INSANITY = not_empty,
		FURY = not_empty,
		PAIN = not_empty,
	}
end

function PitBull4_CombatFader:RecalculateState()
	in_combat = not not UnitAffectingCombat("player")
	has_target = not not UnitExists("target")
	if has_secrets then
		hurt = nil
	elseif UnitHealth("player") < UnitHealthMax("player") then
		hurt = true
	else
		local _, power_token = UnitPowerType("player")
		local func = power_check[power_token]
		hurt = not not (func and func())
	end
end

-- Whether a layout's opacity is decided by the hurt state, the only one that
-- may be unreadable.
local function hurt_decides(layout_db)
	return not in_combat and not (has_target and layout_db.target_enabled) and layout_db.hurt_enabled
end

function PitBull4_CombatFader:PLAYER_REGEN_ENABLED()
	-- this is handled through a timer because PLAYER_TARGET_CHANGED looks funny otherwise
	timerFrame:Show()
end

function PitBull4_CombatFader:UNIT_HEALTH(event, unit)
	if unit ~= "player" then
		return
	end

	return self:PLAYER_REGEN_ENABLED()
end

function PitBull4_CombatFader:GetOpacity(frame)
	local layout_db = self:GetLayoutDB(frame)

	if in_combat then
		return layout_db.in_combat_opacity
	elseif has_target and layout_db.target_enabled then
		return layout_db.target_opacity
	elseif layout_db.hurt_enabled then
		if hurt == nil then
			-- unreadable, :GetSecretAlpha decides
			return nil
		elseif hurt then
			return layout_db.hurt_opacity
		end
	end
	return layout_db.out_of_combat_opacity
end

if has_secrets then
	local curve, curve_key

	--- Return the opacity to use, letting the engine pick between the hurt and
	-- out-of-combat opacities by the player's health. Only applies while the
	-- hurt state is on and neither the combat nor the target state applies.
	-- @param frame the unit frame
	-- @param alpha the opacity the other faders agreed on
	-- @return the opacity to use, which may be a secret
	function PitBull4_CombatFader:GetSecretAlpha(frame, alpha)
		local layout_db = self:GetLayoutDB(frame)
		if not hurt_decides(layout_db) then
			return nil
		end

		-- the engine's result skips the pipeline's clamping, so clamp here,
		-- and to the other faders' opacity, since the lowest one wins
		local low, high = frame.layout_db.opacity_min, frame.layout_db.opacity_max
		if not issecretvalue(alpha) and alpha < high then
			high = alpha
		end
		local hurt_alpha = math.min(math.max(layout_db.hurt_opacity, low), high)
		local full_alpha = math.min(math.max(layout_db.out_of_combat_opacity, low), high)

		local key = ("%s,%s"):format(hurt_alpha, full_alpha)
		if key ~= curve_key then
			curve_key = key
			-- a step curve holds the hurt opacity for any missing health and
			-- changes only at exactly full
			curve = C_CurveUtil.CreateCurve()
			curve:SetType(Enum.LuaCurveType.Step)
			curve:AddPoint(0, hurt_alpha)
			curve:AddPoint(1, full_alpha)
		end
		return UnitHealthPercent("player", true, curve)
	end
end

PitBull4_CombatFader:SetLayoutOptionsFunction(function(self)
	local GetLayoutDB = PitBull4.Options.GetLayoutDB

	local function update()
		PitBull4.Options.UpdateFrames()
		PitBull4:RecheckAllOpacities()
	end

	local function opacity(key, order, name, desc, state_key)
		return {
			type = 'range',
			name = name,
			desc = desc,
			order = order,
			min = 0,
			max = 1,
			isPercent = true,
			get = function(info)
				return GetLayoutDB(self)[key]
			end,
			set = function(info, value)
				GetLayoutDB(self)[key] = value
				update()
			end,
			disabled = state_key and function(info)
				return not GetLayoutDB(self)[state_key]
			end or nil,
			step = 0.01,
			bigStep = 0.05,
		}
	end

	local function state(key, order, name, desc)
		return {
			type = 'toggle',
			name = name,
			desc = desc,
			order = order,
			get = function(info)
				return GetLayoutDB(self)[key]
			end,
			set = function(info, value)
				GetLayoutDB(self)[key] = value
				update()
			end,
		}
	end

	-- ends a row, so each state's switch and opacity share a line
	local function line_break(order)
		return {
			type = 'description',
			name = '',
			order = order,
		}
	end

	return 'in_combat', opacity('in_combat_opacity', 11,
		L["In-combat opacity"],
		L["The opacity to display if the player is in combat."]
	), 'break_in_combat', line_break(12),
	'target_enabled', state('target_enabled', 13,
		L["Target selected"],
		L["Use the target-selected opacity."]
	), 'target', opacity('target_opacity', 14,
		L["Target-selected opacity"],
		L["The opacity to display if the player is selecting a target."],
		'target_enabled'
	), 'break_target', line_break(15),
	'hurt_enabled', state('hurt_enabled', 16,
		L["Hurt"],
		L["Use the hurt opacity."]
	), 'hurt', opacity('hurt_opacity', 17,
		L["Hurt opacity"],
		L["The opacity to display if the player is missing health or mana."],
		'hurt_enabled'
	), 'break_hurt', line_break(18),
	'out_of_combat', opacity('out_of_combat_opacity', 19,
		L["Out-of-combat opacity"],
		L["The opacity to display if the player is out of combat."]
	)
end)
