local assertRecord = require('tests.journal_assertions')
require('tests.mocks')
require("../lib/blizzardEvent")
require("../lib/CombatFilters")
local RLHelper = require("../Core")
local SpellTracker = require("../modules/SpellTracker")
local Builder = require("../utils/CombatEventBuilder")
local mocks = require('tests.mocks')

local function dispatch(module, ...)
    module:handleEvent(blizzardEvent(select(2, ...)))
end

describe('SpellTracker', function()
    describe('COMBAT_LOG_EVENT_UNFILTERED', function()
        local log

        before_each(function()
            log = spy.new(function()
            end)
            SpellTracker.log = log
            SpellTracker:reset()
            mocks:ClearUnitGUIDs()
            RLHelper.currentCombat.firstEnemy = nil
        end)

        for _, scenario in ipairs({
            { 'SPELL_AURA_APPLIED', 'TAUNT', { 355, 694, 1161, 49560, 51399, 56222, 6795, 5209 } },
            { 'SPELL_CAST_SUCCESS', 'TAUNT', { 31789, 20736 } },
            { 'SPELL_CAST_SUCCESS', 'SPELL_USE', { 1044, 19752, 31821, 34600 } },
            { 'SPELL_AURA_APPLIED', 'SPELL_USE', { 10278, 6940, 49016 } },
            { 'SPELL_RESURRECT', 'RESURRECT', { 26994, 48477 } },
            { 'SPELL_DISPEL', 'DISPEL', { 475, 526, 527, 528, 552, 988, 1152, 2782, 4987, 10872, 32375, 32592, 51886 } },
        }) do
            for _, id in ipairs(scenario[3]) do
                it('tracks ' .. scenario[1] .. ' for spell ' .. id, function()
                    dispatch(SpellTracker, 'COMBAT_LOG_EVENT_UNFILTERED', GetTime(), scenario[1],
                        'source', 'Source', 0x514, 'target', 'Target', 0xa48,
                        id, 'Spell', 1, 74792, 'Пожирание души', 32, 'DEBUFF')
                    assert.spy(log).was_called(1)
                    assertRecord(log, { spellId = id, kind = scenario[2] })
                end)
            end
        end

        it('logs first damage to enemy', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestPlayer"):ToEnemy("TestTarget")
                :SpellDamage(12345, "Test Spell", 100):Build())

            assertRecord(log, { sourceName = "TestPlayer", targetName = "TestTarget", kind = "FIRST_DAMAGE", type = "INFO" })
        end)

        it('does not log first damage to ignored combat enemy', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestPlayer"):ToEnemy('Робот "Бей-Молоти"')
                :SpellDamage(12345, "Test Spell", 100):Build())

            assert.spy(log).was_not_called()
        end)

        it('logs first direct heal to Valithria', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Всёпадаем"):ToEnemy("Валитрия Сноходица")
                :SpellHeal(54968, "Символ Света небес", 6038):Build())

            assertRecord(log, { sourceName = "Всёпадаем", targetName = "Валитрия Сноходица", kind = "FIRST_HEAL", type = "INFO" })
        end)

        it('logs first periodic heal to Valithria', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Bultuzor"):ToEnemy("Валитрия Сноходица")
                :PeriodicHeal(61301, "Быстрина", 1674):Build())

            assertRecord(log, { sourceName = "Bultuzor", targetName = "Валитрия Сноходица", kind = "FIRST_HEAL", type = "INFO" })
        end)

        it('ignores zero amount Valithria heals', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Всёпадаем"):ToEnemy("Валитрия Сноходица")
                :SpellHeal(54968, "Символ Света небес", 0):Build())

            assert.spy(log).was_not_called()
        end)

        it('logs Valithria first heal only once per reset', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Всёпадаем"):ToEnemy("Валитрия Сноходица")
                :SpellHeal(54968, "Символ Света небес", 6038):Build())
            dispatch(SpellTracker, Builder:New():FromPlayer("Bultuzor"):ToEnemy("Валитрия Сноходица")
                :SpellHeal(61301, "Быстрина", 5205):Build())

            assert.spy(log).was_called(1)
        end)

        it('logs taunt spell cast', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestWarrior"):ToEnemy("TestTarget")
                :ApplyAura(355, "Taunt"):Build())

            assertRecord(log, { spellId = 355, sourceName = "TestWarrior", targetName = "TestTarget", kind = "TAUNT", type = "INFO" })
        end)

        it('still logs druid Challenging Roar', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestDruid"):ToEnemy("TestTarget")
                :ApplyAura(5209, "Challenging Roar"):Build())

            assertRecord(log, { spellId = 5209, sourceName = "TestDruid", targetName = "TestTarget", kind = "TAUNT", type = "INFO" })
        end)

        it('logs death grip spell cast', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestDK"):ToEnemy("TestTarget"):ApplyAura(
                49560, "Death Grip"):Build())

            assertRecord(log, { spellId = 49560, sourceName = "TestDK", targetName = "TestTarget", kind = "TAUNT", type = "INFO" })
        end)

        it('logs Корона', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestPaladin"):ToEnemy("TestTarget")
                :ApplyAura(10278, "Seal of Protection"):Build())

            assertRecord(log, { spellId = 10278, sourceName = "TestPaladin", targetName = "TestTarget", kind = "SPELL_USE", type = "INFO" })
        end)

        it('logs Divine Intervention on spell cast success', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestPaladin"):ToPlayer("TargetPlayer")
                :CastSuccess(19752, "Божественное вмешательство"):Build())

            assertRecord(log, { spellId = 19752, sourceName = "TestPaladin", targetName = "TargetPlayer", kind = "SPELL_USE", type = "INFO" })
        end)

        it('logs Righteous Defense on spell cast success', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Julian"):ToPlayer("Soxen")
                :CastSuccess(31789, "Праведная защита"):Build())

            assertRecord(log, { spellId = 31789, sourceName = "Julian", targetName = "Soxen", kind = "TAUNT", type = "INFO" })
        end)

        it('logs Aura Mastery only on spell cast success', function()
            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_CAST_SUCCESS",
                "0x0000000000000001", "Palanessa", 0x512, "0x0000000000000000", nil, 0x80000000,
                31821, "Мастер аур", 0x1)
            assert.spy(log).was_called(1)
            assertRecord(log, { spellId = 31821, sourceName = "Palanessa", kind = "SPELL_USE", type = "INFO" })

            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_AURA_APPLIED",
                "0x0000000000000001", "Palanessa", 0x512, "0x0000000000000001", "Palanessa", 0x512,
                31821, "Мастер аур", 0x1, "BUFF")

            assert.spy(log).was_called(1)
            assertRecord(log, { spellId = 31821, sourceName = "Palanessa", kind = "SPELL_USE", type = "INFO" })
        end)

        it('logs Hand of Freedom only on spell cast success', function()
            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_CAST_SUCCESS",
                "0x0000000000000001", "Tilasha", 0x511, "0x000000000016742E", "Sensei", 0x4000514,
                1044, "Длань свободы", 0x2)
            assert.spy(log).was_called(1)
            assertRecord(log, { spellId = 1044, sourceName = "Tilasha", targetName = "Sensei", kind = "SPELL_USE", type = "INFO" })

            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_AURA_APPLIED",
                "0x0000000000000001", "Tilasha", 0x511, "0x000000000016742E", "Sensei", 0x4000514,
                1044, "Длань свободы", 0x2, "BUFF")

            assert.spy(log).was_called(1)
            assertRecord(log, { spellId = 1044, sourceName = "Tilasha", targetName = "Sensei", kind = "SPELL_USE", type = "INFO" })
        end)

        it('does not log Holy Wrath on spell cast success', function()
            RLHelper.currentCombat.firstEnemy = "Король-лич"
            RLHelper.currentInstanceId = 631

            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_CAST_SUCCESS",
                "0x0000000000000001", "Tilasha", 0x511, "0x0000000000000000", nil, 0x80000000,
                48817, "Гнев небес", 0x2)

            assert.spy(log).was_not_called()
        end)

        it('logs Holy Wrath damage hits during Lich King combat', function()
            RLHelper.currentCombat.firstEnemy = "Король-лич"
            RLHelper.currentInstanceId = 631
            dispatch(SpellTracker, Builder:New():FromPlayer("Primer"):ToEnemy("PrimerTarget")
                :SpellDamage(12345, "Primer Spell", 100):Build())
            log:clear()

            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_DAMAGE",
                "0x0000000000000001", "Tilasha", 0x511, "0xF13000872F5F75E2", "Нерубский землеглот", 0xa48,
                48817, "Гнев небес", 0x2, 4166, 0, 2, 0, 0, 0, nil, nil, nil)

            assert.spy(log).was_called(1)
            assertRecord(log, { spellId = 48817, sourceName = "Tilasha", targetName = "Нерубский землеглот", kind = "SPELL_USE", type = "INFO" })
        end)

        it('does not log Holy Wrath aura applications', function()
            RLHelper.currentCombat.firstEnemy = "Король-лич"
            RLHelper.currentInstanceId = 631

            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_AURA_APPLIED",
                "0x0000000000000001", "Tilasha", 0x511, "0xF13000872F5F75E2", "Нерубский землеглот", 0xa48,
                48817, "Гнев небес", 0x2, "DEBUFF")

            assert.spy(log).was_not_called()
        end)

        it('does not log Holy Wrath damage outside Lich King combat', function()
            RLHelper.currentCombat.firstEnemy = "Халион"
            RLHelper.currentInstanceId = 631
            dispatch(SpellTracker, Builder:New():FromPlayer("Primer"):ToEnemy("PrimerTarget")
                :SpellDamage(12345, "Primer Spell", 100):Build())
            log:clear()

            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_DAMAGE",
                "0x0000000000000001", "Tilasha", 0x511, "0xF13000872F5F75E2", "Нерубский землеглот", 0xa48,
                48817, "Гнев небес", 0x2, 4166, 0, 2, 0, 0, 0, nil, nil, nil)

            assert.spy(log).was_not_called()
        end)

        it('does not log Holy Wrath damage outside Icecrown Citadel', function()
            RLHelper.currentCombat.firstEnemy = "Король-лич"
            RLHelper.currentInstanceId = 724
            dispatch(SpellTracker, Builder:New():FromPlayer("Primer"):ToEnemy("PrimerTarget")
                :SpellDamage(12345, "Primer Spell", 100):Build())
            log:clear()

            dispatch(SpellTracker, "COMBAT_LOG_EVENT_UNFILTERED", GetTime(), "SPELL_DAMAGE",
                "0x0000000000000001", "Tilasha", 0x511, "0xF13000872F5F75E2", "Нерубский землеглот", 0xa48,
                48817, "Гнев небес", 0x2, 4166, 0, 2, 0, 0, 0, nil, nil, nil)

            assert.spy(log).was_not_called()
        end)

        it('logs Hand of Sacrifice on aura applied', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Всёпадаем"):ToPlayer("Брюсуиллис")
                :ApplyAura(6940, "Длань жертвенности"):Build())

            assertRecord(log, { spellId = 6940, sourceName = "Всёпадаем", targetName = "Брюсуиллис", kind = "SPELL_USE", type = "INFO" })
        end)

        it('logs Death Knight Hysteria target on aura applied', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Дк"):ToPlayer("Рога")
                :ApplyAura(49016, "Истерия", "BUFF"):Build())

            assertRecord(log, { spellId = 49016, sourceName = "Дк", targetName = "Рога", kind = "SPELL_USE", type = "INFO" })
        end)

        it('ignores non-tracked spells', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestCaster"):ToEnemy("TestTarget")
                :ApplyAura(12345, "Random Spell"):Build())

            assert.spy(log).was_not_called()
        end)

        it('logs successful Dispel Magic dispel', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Вольнож"):ToPlayer("Valgallaa")
                :Dispel(988, "Рассеивание заклинаний", 74792, "Пожирание души", 32, "BUFF"):Build())

            assertRecord(log, { spellId = 988, sourceName = "Вольнож", targetName = "Valgallaa", kind = "DISPEL", type = "INFO" })
        end)

        it('logs successful Remove Curse dispel', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Волыно"):ToPlayer("Биполярник")
                :Dispel(2782, "Снятие проклятия", 74795, "Метка пожирания", 32, "BUFF"):Build())

            assertRecord(log, { spellId = 2782, sourceName = "Волыно", targetName = "Биполярник", kind = "DISPEL", type = "INFO" })
        end)

        it('shows Frost Trap and Tranquilizing Shot once in All and never in Errors', function()
            local function cast(subevent, id, name, target)
                dispatch(SpellTracker, 'COMBAT_LOG_EVENT_UNFILTERED', GetTime(), subevent,
                    'hunter', 'Охотник', 0x514, target and 'boss' or '0x0000000000000000',
                    target, target and 0xa48 or 0x80000000, id, name, 1, 33206, 'Подавление боли', 2, 'BUFF')
            end
            cast('SPELL_CAST_FAILED', 13809, 'Ледяная ловушка')
            cast('SPELL_CAST_SUCCESS', 13809, 'Ледяная ловушка')
            cast('SPELL_CREATE', 13809, 'Ледяная ловушка', 'Ловушка')
            cast('SPELL_CAST_FAILED', 19801, 'Усмиряющий выстрел')
            cast('SPELL_CAST_SUCCESS', 19801, 'Усмиряющий выстрел', 'Босс')
            cast('SPELL_DISPEL', 19801, 'Усмиряющий выстрел', 'Босс')
            assert.spy(log).was_called(2)
            for i, id in ipairs({ 13809, 19801 }) do
                local entry = log.calls[i].vals[1]
                assert.equals('Охотник', entry.source.name)
                assert.equals(id, entry.spellId)
                assert.equals('SPELL_USE', entry.kind)
                assert.equals('INFO', entry.type)
                for _, record in ipairs({ entry, RLHelperJournal.Copy(entry) }) do
                    assert.is_true(RLHelperJournal.Visible(record, 'ALL'))
                    assert.is_false(RLHelperJournal.Visible(record, 'ERRORS'))
                end
            end
            assert.equals('Босс', log.calls[2].vals[1].target.name)
        end)

        it('ignores non-whitelisted dispels', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("Охотник"):ToEnemy("Леди Смертный Шепот")
                :Dispel(19801, "Усмиряющий выстрел", 33206, "Подавление боли", 2, "BUFF"):Build())

            assert.spy(log).was_not_called()
        end)

        it('does not log hand of reckoning on aura applied alone', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestPaladin"):ToEnemy("TestTarget")
                :ApplyAura(62124, "Hand of Reckoning"):Build())

            assert.spy(log).was_not_called()
        end)

        it('logs hand of reckoning once when target changes to paladin', function()
            local eventName, timestamp, event, sourceGUID, sourceName, sourceFlags, destGUID, destName, destFlags,
                spellId, spellName, spellSchool, auraType =
                Builder:New():FromPlayer("TestPaladin"):ToEnemy("TestTarget"):ApplyAura(62124, "Hand of Reckoning")
                    :Build()

            dispatch(SpellTracker, eventName, timestamp, event, sourceGUID, sourceName, sourceFlags,
                destGUID, destName, destFlags, spellId, spellName, spellSchool, auraType)
            mocks:SetUnitGUID("target", destGUID)
            mocks:SetUnitGUID("targettarget", sourceGUID)
            SpellTracker:UNIT_TARGET("UNIT_TARGET", "target")

            assert.spy(log).was_called(1)
            assertRecord(log, { spellId = 62124, sourceName = "TestPaladin", targetName = "TestTarget", kind = "TAUNT", type = "INFO" })
        end)

        it('logs druid battle resurrection on spell resurrect', function()
            dispatch(SpellTracker, Builder:New():FromPlayer("TestDruid"):ToPlayer("DeadPlayer")
                :Resurrect(48477, "Rebirth"):Build())

            assertRecord(log, { spellId = 48477, sourceName = "TestDruid", targetName = "DeadPlayer", kind = "RESURRECT", type = "INFO" })
        end)

        it('clears pending hand of reckoning on the next paladin spell', function()
            local eventName, timestamp, event, sourceGUID, sourceName, sourceFlags, destGUID, destName, destFlags,
                spellId, spellName, spellSchool, auraType =
                Builder:New():FromPlayer("TestPaladin"):ToEnemy("TestTarget"):ApplyAura(62124, "Hand of Reckoning")
                    :Build()

            dispatch(SpellTracker, eventName, timestamp, event, sourceGUID, sourceName, sourceFlags,
                destGUID, destName, destFlags, spellId, spellName, spellSchool, auraType)

            dispatch(SpellTracker, Builder:New():FromPlayer("TestPaladin"):ToEnemy("AnotherTarget")
                :ApplyAura(12345, "Random Spell"):Build())

            mocks:SetUnitGUID("target", destGUID)
            mocks:SetUnitGUID("targettarget", sourceGUID)
            SpellTracker:UNIT_TARGET("UNIT_TARGET", "target")

            assert.spy(log).was_not_called()
        end)
    end)

end)
