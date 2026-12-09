-- "Suggest a move": in 1-player mode, on the human's turn, the engine's Hard
-- search marks a legal turn for the human's side (piece, destination, piece
-- taken), without playing it. It is never offered when the game is over,
-- against a second human, on the AI's turn or halfway through a turn, and
-- a tap, Undo or a new game drops it, even one still being worked out.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
package.path = DIR .. "?.lua;" .. package.path

describe("Morris suggest a move", function()
    local saved = {}
    local Screen, Board

    -- Every other module is a stub: any field is another stub, and calling
    -- one returns its last argument, so Class:extend{} returns its table
    -- and _("x") returns "x".
    local function stub()
        return setmetatable({}, {
            __index = function(t, k) local s = stub(); rawset(t, k, s); return s end,
            __call  = function(_, a, b) if b ~= nil then return b end return a end,
        })
    end
    local function stubSearcher(name)
        return function() return stub() end, name
    end

    setup(function()
        for k, v in pairs(package.loaded) do saved[k] = v end
        for _, name in ipairs{ "screen_base", "menu_helper", "i18n", "grid_widget_base",
                                "ui/uimanager" } do
            package.loaded[name] = stub()
        end
        local searchers = package.searchers or package.loaders
        searchers[#searchers + 1] = stubSearcher
        Screen = dofile(DIR .. "screen.lua")
        Board = package.loaded[DIR .. "board"]
    end)

    teardown(function()
        local searchers = package.searchers or package.loaders
        for i = #searchers, 1, -1 do
            if searchers[i] == stubSearcher then table.remove(searchers, i) end
        end
        for k in pairs(package.loaded) do
            if saved[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved) do package.loaded[k] = v end
    end)

    -- A screen on a fresh game (methods it does not define do nothing);
    -- deferred actions queue up in `pending` until run by hand, and
    -- cancelScheduled drops them as ScreenBase does.
    local function newScreen(settings)
        settings = settings or {}
        local scr = setmetatable({
            plugin = {
                getSetting  = function(_, k, d) if settings[k] == nil then return d end return settings[k] end,
                saveSetting = function(_, k, v) settings[k] = v end,
                saveState   = function() end,
            },
            board_widget = { refresh = function() end },
            pending      = {},
            schedule     = function(self, _, fn) self.pending[#self.pending + 1] = fn end,
            cancelScheduled = function(self) self.pending = {} end,
            buildLayout  = function() end,
            updateStatus = function(self, msg)
                if not msg and self.suggestion then msg = "Suggested move highlighted" end
                self.status = msg
            end,
        }, { __index = function(_, k)
            if Screen[k] ~= nil then return Screen[k] end
            -- Plain fields the screen keeps; anything else is a method that does nothing.
            if k == "suggestion" or k == "_suggest_seq" or k == "selected"
                or k == "ai_pending" or k == "status" then return nil end
            return function() end
        end })
        scr.board = Board:new()
        scr.board:reset()
        return scr
    end

    local function runPending(scr)
        local list = scr.pending
        scr.pending = {}
        for _, fn in ipairs(list) do fn() end
    end

    local function isLegal(board, m)
        for _, mv in ipairs(board:legalMoves()) do
            if mv.from == m.from and mv.to == m.to and mv.rem == m.rem then return true end
        end
        return false
    end

    it("marks a legal turn for the human's side and does not play it", function()
        for _, color in ipairs{ 1, 2 } do
            local scr = newScreen{ color = color }
            if color == 2 then
                scr.board:play(scr.board:getAIMove("easy"))  -- the AI (White) opens
            end
            assert.equals(color, scr.board.turn)
            local before = scr.board:serialize()
            scr:onSuggest()
            assert.equals("Thinking…", scr.status)
            assert.is_nil(scr.suggestion)
            runPending(scr)
            local m = scr.suggestion
            assert.is_table(m)
            assert.is_true(isLegal(scr.board, m))
            assert.same(before, scr.board:serialize())
            assert.equals("Suggested move highlighted", scr.status)
            assert.is_true(scr:_highlight().targets[m.to])
        end
    end)

    it("suggests the mill and the piece it takes", function()
        local scr = newScreen()
        local b = scr.board
        -- White holds two points of the 1-2-3 mill; the third is free.
        b.cells[1], b.cells[2] = 1, 1
        b.cells[10] = 2
        b.hand = { 7, 8 }
        b.count = { 2, 1 }
        scr:onSuggest()
        runPending(scr)
        assert.same({ from = 0, to = 3, rem = 10 }, scr.suggestion)
        assert.is_true(scr:_highlight().removable[10])
    end)

    it("is not offered when the game is over, against a human, on the AI's turn or mid-turn", function()
        local scr = newScreen{ players = 2 }
        assert.is_false(scr:canSuggest())
        scr:onSuggest()
        assert.equals(0, #scr.pending)

        scr = newScreen{ color = 2 }  -- White, the AI, opens
        assert.is_false(scr:canSuggest())

        scr = newScreen()
        scr.board.status = "over"
        assert.is_false(scr:canSuggest())
        scr:onSuggest()
        assert.equals(0, #scr.pending)

        scr = newScreen()
        scr.board.pending = { from = 0, to = 3 }  -- a mill waiting for its removal
        assert.is_false(scr:canSuggest())
    end)

    it("is dropped by a new game and by Undo, even while being worked out", function()
        local scr = newScreen()
        scr:onSuggest()
        local stale = scr.pending[1]
        scr:onNewGame()
        assert.equals(0, #scr.pending)
        stale()   -- an action that ran anyway must not mark the new game
        assert.is_nil(scr.suggestion)

        -- One turn each, then a suggestion, then Undo.
        scr:onPointTap(1)
        runPending(scr)                        -- the AI replies
        assert.equals(1, scr.board.turn)
        scr:onSuggest()
        stale = scr.pending[1]
        scr:onUndo()
        assert.equals(0, #scr.pending)
        stale()
        assert.is_nil(scr.suggestion)

        scr:onPointTap(1)
        runPending(scr)
        scr:onSuggest()
        runPending(scr)
        assert.is_table(scr.suggestion)
        scr:onUndo()
        assert.is_nil(scr.suggestion)
    end)

    it("is cleared by the human's next tap", function()
        local scr = newScreen()
        scr:onSuggest()
        runPending(scr)
        local m = scr.suggestion
        scr:onPointTap(m.to)
        assert.is_nil(scr.suggestion)
        assert.same({}, scr:_highlight())
    end)
end)
