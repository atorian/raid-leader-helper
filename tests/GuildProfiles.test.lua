require('tests.mocks')
local addon = require('Core')

-- Exercise the bundled AceDB rather than duplicating its profile behavior in mocks.
local function newDatabase(saved, player, realm)
    local env = setmetatable({
        LibStub = false,
        strmatch = string.match,
        loadstring = loadstring or load,
        UnitName = function() return player or 'Player' end,
        GetRealmName = function() return realm or 'Realm' end,
        UnitClass = function() return 'Warrior', 'WARRIOR' end,
        UnitRace = function() return 'Human', 'Human' end,
        UnitFactionGroup = function() return 'Alliance' end,
        GetCVar = function() return 'eu' end,
        GetLocale = function() return 'ruRU' end,
        CreateFrame = function() return { SetScript = function() end, RegisterEvent = function() end } end,
    }, { __index = _G })
    env._G = env
    for _, path in ipairs({ 'Libs/LibStub/LibStub.lua',
        'Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua', 'Libs/AceDB-3.0/AceDB-3.0.lua' }) do
        if setfenv then
            setfenv(assert(loadfile(path)), env)()
        else
            assert(loadfile(path, 't', env))()
        end
    end
    return env.LibStub('AceDB-3.0'):New(saved, { profile = { theme = 'current', gpAwardButtonsEnabled = true }, char = {} }, true)
end

describe('Guild settings profiles', function()
    local originalGuildInfo, originalIsInGuild, guild, inGuild, saved, helper

    before_each(function()
        originalGuildInfo, originalIsInGuild = GetGuildInfo, IsInGuild
        guild, inGuild = 'Guild A', true
        _G.GetGuildInfo = function() return guild end
        _G.IsInGuild = function() return inGuild end
        saved = { profiles = { Default = { theme = 'minimal', pullCancelMessage = 'Cancel',
            gpAwardButtonsEnabled = false, epAwards = { amounts = { icc = 0 } } } } }
        helper = setmetatable({ db = newDatabase(saved) }, { __index = addon })
    end)

    after_each(function()
        _G.GetGuildInfo, _G.IsInGuild = originalGuildInfo, originalIsInGuild
    end)

    it('seeds guild profiles once, shares them across characters and realms, and preserves personal data', function()
        local character = helper.db.char
        character.combatHistoryV2 = { combats = { 'history' } }
        character.dpsResults = { saved = true }
        character.epAwards = { awards = { icc = 7000 } }
        assert.is_true(helper:UpdateGuildProfile())
        assert.equals('Guild: Guild A', helper.db:GetCurrentProfile())
        assert.equals('minimal', helper.db.profile.theme)
        assert.is_false(helper.db.profile.gpAwardButtonsEnabled)
        assert.equals(0, helper.db.profile.epAwards.amounts.icc)
        helper.db.profile.epAwards.amounts.icc = 8000

        local other = setmetatable({ db = newDatabase(saved, 'Alt', 'Other Realm') }, { __index = addon })
        other:UpdateGuildProfile()
        assert.equals(8000, other.db.profile.epAwards.amounts.icc)
        assert.equals('Guild: Guild A', saved.profileKeys['Alt - Other Realm'])
        assert.equals(0, saved.profiles.Default.epAwards.amounts.icc)
        assert.equals(character, helper.db.char)
        assert.same({ combats = { 'history' } }, character.combatHistoryV2)
        assert.same({ saved = true }, character.dpsResults)
        assert.same({ awards = { icc = 7000 } }, character.epAwards)
    end)

    it('keeps different guilds and the unguilded profile independent through leave and rejoin', function()
        helper:UpdateGuildProfile()
        helper.db.profile.pullCancelMessage = 'A'
        guild = 'Guild B'
        helper:PLAYER_GUILD_UPDATE('PLAYER_GUILD_UPDATE', 'player')
        assert.equals('Cancel', helper.db.profile.pullCancelMessage)
        helper.db.profile.pullCancelMessage = 'B'
        guild, inGuild = nil, false
        helper:PLAYER_GUILD_UPDATE('PLAYER_GUILD_UPDATE', 'player')
        assert.equals('Default', helper.db:GetCurrentProfile())
        assert.equals('Cancel', helper.db.profile.pullCancelMessage)
        guild, inGuild = 'Guild A', true
        helper:UpdateGuildProfile()
        assert.equals('A', helper.db.profile.pullCancelMessage)
        guild = 'Guild B'
        helper:UpdateGuildProfile()
        assert.equals('B', helper.db.profile.pullCancelMessage)
    end)

    it('waits for the guild name and ignores other units without reapplying a known profile', function()
        helper:UpdateGuildProfile()
        local refreshes = 0
        helper.mainFrame = {}
        helper.ApplyProfileSettings = function() refreshes = refreshes + 1 end
        guild = nil
        assert.is_false(helper:UpdateGuildProfile())
        assert.equals('Guild: Guild A', helper.db:GetCurrentProfile())
        guild = 'Guild B'
        helper:PLAYER_GUILD_UPDATE('PLAYER_GUILD_UPDATE', 'party1')
        assert.equals('Guild: Guild A', helper.db:GetCurrentProfile())
        helper:UpdateGuildProfile('GUILD_ROSTER_UPDATE')
        assert.equals('Guild: Guild B', helper.db:GetCurrentProfile())
        helper:UpdateGuildProfile('GUILD_ROSTER_UPDATE')
        assert.equals(1, refreshes)
    end)

    it('keeps the manual choice per character across reload and resumes automatic selection', function()
        helper:UpdateGuildProfile()
        saved.profiles['Guild: Guild B'] = { discordLink = 'B' }
        helper.db.char.manualProfile = 'Guild: Guild B'
        helper:UpdateGuildProfile()
        helper.db.profile.discordLink = 'Edited'
        helper.db = newDatabase(saved)
        helper:UpdateGuildProfile('GUILD_ROSTER_UPDATE')
        assert.equals('Guild: Guild B', helper.db:GetCurrentProfile())
        assert.equals('Edited', helper.db.profile.discordLink)
        local alt = setmetatable({ db = newDatabase(saved, 'Alt') }, { __index = addon })
        alt:UpdateGuildProfile()
        assert.equals('Guild: Guild A', alt.db:GetCurrentProfile())
        helper.db.char.manualProfile = nil
        helper:UpdateGuildProfile()
        assert.equals('Guild: Guild A', helper.db:GetCurrentProfile())
        assert.is_nil(helper.db.profile.discordLink)
    end)

    it('imports into the selected guild without changing another guild or character history', function()
        helper:UpdateGuildProfile()
        helper.db.profile.pullCancelMessage = 'A'
        guild = 'Guild B'
        helper:UpdateGuildProfile()
        helper.ApplyProfileSettings = function() end
        helper.db.char.combatHistoryV2 = { combats = { 'keep' } }
        local text = assert(RLHelperSettingsTransfer.Export({ pullCancelMessage = 'Imported' }))
        assert.is_true(helper:ImportSettings(text))
        assert.equals('Imported', helper.db.profile.pullCancelMessage)
        assert.equals('A', saved.profiles['Guild: Guild A'].pullCancelMessage)
        assert.same({ combats = { 'keep' } }, helper.db.char.combatHistoryV2)
    end)

    it('refreshes runtime settings after selecting an existing guild profile', function()
        saved.profiles['Guild: Guild B'] = { theme = 'minimal', gpAwardButtonsEnabled = true,
            epAwards = { rt = '21:00', dpsSource = 'Skada' } }
        local applied, source, rt, refreshed = {}, nil, nil, false
        local ep = {
            GetSettings = function() return helper.db.profile.epAwards end,
            SetRT = function(_, value) rt = value end,
            SetDPSSource = function(_, value) source = value end,
        }
        helper.GetModule = function() return ep end
        helper.mainFrame = {}
        for _, name in ipairs({ 'SetTheme', 'MinimizeWindow', 'RefreshDiscordButton', 'RefreshGPAwardButtons' }) do
            helper[name] = function() applied[name] = helper.db:GetCurrentProfile() end
        end
        helper.refreshOptions = function() refreshed = true end
        guild = 'Guild B'
        helper:UpdateGuildProfile()
        for _, name in ipairs({ 'SetTheme', 'MinimizeWindow', 'RefreshDiscordButton', 'RefreshGPAwardButtons' }) do
            assert.equals('Guild: Guild B', applied[name])
        end
        assert.equals('21:00', rt)
        assert.equals('Skada', source)
        assert.is_true(refreshed)
    end)
end)
