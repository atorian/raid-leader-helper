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

    describe('Discord toolbar output', function()
        local ui, globals, previous, sent, notices, menu, link, cancel
        local common = 'Наш канал https://discord.gg/old'
        local guildLink = 'Гильдия https://discord.gg/new'
        local stop = 'ГАЛЯ, ОТМЕНА!'
        local function selectProfile(label)
            local choices = {}
            _G.UIDropDownMenu_AddButton = function(info) choices[info.text] = info end
            menu.initialize(menu)
            assert(choices[label]).func()
        end
        local function typeText(box, text)
            box.scripts.OnEditFocusGained(box)
            box:SetText(text)
            box.scripts.OnTextChanged(box, true)
        end
        local function clickDiscord()
            local button = addon.mainFrame.discordButton
            button:GetScript('OnClick')(button, 'LeftButton')
        end
        before_each(function()
            ui, globals, previous, sent, notices = require('tests.frame_mock')(), {}, {}, {}, {}
            for _, key in ipairs({ 'UIParent', 'CreateFrame', 'InterfaceOptions_AddCategory',
                'UIDropDownMenu_AddButton', 'GetScreenWidth', 'GetScreenHeight', 'SendChatMessage',
                'GetRealNumRaidMembers', 'UnitIsGroupLeader' }) do globals[key] = _G[key] or false end
            for key, value in pairs(addon) do previous[key] = value end
            _G.UIParent, _G.CreateFrame = ui.newFrame('Frame'), ui.newFrame
            _G.InterfaceOptions_AddCategory = function() end
            _G.GetScreenWidth, _G.GetScreenHeight = function() return 1920 end, function() return 1080 end
            _G.GetRealNumRaidMembers = function() return 25 end
            _G.UnitIsGroupLeader = function() return true end
            _G.SendChatMessage = function(text, channel) sent[#sent + 1] = { text, channel } end
            addon.Print = function(_, text) notices[#notices + 1] = text end
            saved.profiles.Default.discordLink, saved.profiles.Default.pullCancelMessage = common, stop
            addon.db, addon.mainFrame, addon.themeButtons = helper.db, nil, nil
            addon.currentCombat, addon.journalView = { events = {} }, 'ALL'
            addon:UpdateGuildProfile()
            addon:CreateMainFrame()
            addon:CreateOptionsPanel()
            addon.optionsPanel:GetScript('OnShow')()
            menu, link, cancel = ui.namedFrames.RLHelperProfileDropdown, ui.namedFrames.RLHelperDiscordLinkEditBox,
                ui.namedFrames.RLHelperPullCancelEditBox
        end)
        after_each(function()
            ui.restoreGlobals()
            for key, value in pairs(globals) do _G[key] = value or nil end
            for key in pairs(addon) do if previous[key] == nil then addon[key] = nil end end
            for key, value in pairs(previous) do addon[key] = value end
        end)

        it('sends one exact message per click across guild, common, empty and reloaded profiles', function()
            typeText(link, guildLink)
            clickDiscord()
            selectProfile('Общий')
            clickDiscord()
            typeText(link, '')
            assert.is_false(addon.mainFrame.discordButton:IsShown())
            clickDiscord()
            selectProfile('Guild A')
            assert.is_true(addon.mainFrame.discordButton:IsShown())
            assert.equals(guildLink, link:GetText())
            assert.equals(stop, cancel:GetText())
            _G.GetRealNumRaidMembers = function() return 0 end
            clickDiscord()
            addon.db = newDatabase(RLHelperJournal.Copy(saved))
            addon:UpdateGuildProfile()
            addon.optionsPanel:GetScript('OnShow')()
            clickDiscord()
            assert.same({ { guildLink, 'RAID_WARNING' }, { common, 'RAID_WARNING' },
                { guildLink, 'PARTY' }, { guildLink, 'PARTY' } }, sent)
        end)

        it('replaces an old invite when a new one is pasted without selecting the old text', function()
            for _, combined in ipairs({ common .. guildLink, guildLink .. common }) do
                typeText(link, combined)
                assert.equals(guildLink, link:GetText())
                assert.equals(guildLink, addon.db.profile.discordLink)
                assert.equals(stop, addon.db.profile.pullCancelMessage)
                clickDiscord()
                typeText(link, common)
            end
            assert.same({ { guildLink, 'RAID_WARNING' }, { guildLink, 'RAID_WARNING' } }, sent)
        end)

        it('does not strip the old link and leak the cancellation when a mixed string is pasted', function()
            typeText(link, common .. stop .. guildLink)
            clickDiscord()
            assert.same({}, sent)
            assert.equals(1, #notices)
            assert.equals(stop, cancel:GetText())
        end)

        it('does not send a saved mixture of two invites and a pull cancellation', function()
            local mixed = common .. stop .. guildLink
            saved.profiles['Guild: Guild A'].discordLink = mixed
            addon.db = newDatabase(RLHelperJournal.Copy(saved))
            addon.optionsPanel:GetScript('OnShow')()
            clickDiscord()
            assert.same({}, sent)
            assert.equals(1, #notices)
            assert.equals(mixed, link:GetText())
            typeText(link, guildLink)
            clickDiscord()
            assert.same({ { guildLink, 'RAID_WARNING' } }, sent)
        end)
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
