--[[
    Forsaken Detector — gift door contents inspector  (lobby / battle pass)
    ------------------------------------------------------------------
    Scope: the Spectre Express pass gift screen — three presents labelled
    I / II / III. The only payouts are candy canes and the Golden Ticket,
    so the panel is built around exactly those two outcomes.

    Load order matters here. The panel is built first, using nothing but
    plain Roblox Instance API. Every executor-specific call after that runs
    inside its own pcall and reports on screen. A missing capability can no
    longer blank the panel or stop the loop — the worst case is one red
    line saying which piece is absent.

    Core detection uses zero executor functions, so F3 always works:
      1. name pattern on an enabled ScreenGui
      2. three sibling labels reading I / II / III
      3. three image buttons sharing one asset id, distinct X positions
         (this is the actual door UI — it survives any renaming)

    Everything tunable lives in CONFIG.
]]

-- Bumped on every push. Printed in the panel so a cached copy of the chunk
-- is impossible to mistake for a fresh one.
local BUILD = "2026-12-14.7"

-- ══════════════════════════════════════════════════════════════════════
-- LOADER  — idempotent: an earlier instance is torn down, never refused
-- ══════════════════════════════════════════════════════════════════════

local G = (function()
    local ok, g = pcall(function() return getgenv() end)
    if ok and type(g) == "table" then return g end
    return _G
end)()

print(("[FD] build %s starting"):format(BUILD))

if type(G.ForsakenDetectorUnload) == "function" then
    pcall(G.ForsakenDetectorUnload)
end
G.ForsakenDetectorLoaded = true

-- ══════════════════════════════════════════════════════════════════════
-- CONFIG
-- ══════════════════════════════════════════════════════════════════════

local CONFIG = {
    PollInterval  = 0.25,
    MaxNodes      = 4000,
    MaxDepth      = 10,
    MaxTableItems = 60,
    HistorySize   = 400,
    AutoPick      = false,
    AutoPickDelay = 0.35,
    ShowImages    = true,

    -- SafeMode = true keeps the script out of the game's Luau internals
    -- entirely: no __namecall hook, no disabling of the client's own
    -- connections. Everything below still works — door detection, tree
    -- dump, F3 — because all of it is plain Instance reflection.
    -- Set to false only if you accept a reconnect when the executor's
    -- metamethod API misbehaves.
    SafeMode = true,

    Width  = 580,
    Height = 420,

    Patterns = {
        "workshop", "exchange", "pass", "gift", "present", "door",
        "spectre", "express", "carriage", "reward", "ticket", "lucky", "roll",
    },

    -- Attribute keys that exist on every door regardless of payout. Live
    -- capture off WorkshopEventUI shows these as pure cosmetic noise; they
    -- are skipped unless their value itself names a reward.
    IgnoreAttrs = {
        plaque_tier = true, plaque_tier_shine = true, redinside = true,
        toys_icon = true, void_ring_boil = true, void_core = true,
        door_hole = true, door_glow = true, door_shut_boil = true,
        door_open_boil = true, doorlabel = true, pickdoor = true,
        doorstate = true, doorstateid = true,
    },

    RewardTokens = {
        "ticket", "golden", "candy", "cane", "билет", "конфет",
    },

    DoorLabels = {
        [1] = { "1", "i", "one", "door1", "gift1", "present1" },
        [2] = { "2", "ii", "two", "door2", "gift2", "present2" },
        [3] = { "3", "iii", "three", "door3", "gift3", "present3" },
    },
}

-- ══════════════════════════════════════════════════════════════════════
-- SERVICES / EXECUTOR PROBE
-- ══════════════════════════════════════════════════════════════════════

local Players   = game:GetService("Players")
local RS        = game:GetService("ReplicatedStorage")
local LP        = Players.LocalPlayer
local PlayerGui = LP:WaitForChild("PlayerGui")

local ENV = (function()
    local ok, e = pcall(function() return getfenv() end)
    if ok and type(e) == "table" then return e end
    return _G
end)()

local function has(fn) return type(ENV[fn]) == "function" end

local CAP = {
    hookmetamethod    = has("hookmetamethod"),
    getrawmetatable   = has("getrawmetatable"),
    setreadonly       = has("setreadonly"),
    newcclosure       = has("newcclosure"),
    getnamecallmethod = has("getnamecallmethod"),
    getconnections    = has("getconnections"),
    firesignal        = has("firesignal"),
}

-- ══════════════════════════════════════════════════════════════════════
-- SERIALIZER
-- ══════════════════════════════════════════════════════════════════════

local function fmt(v, depth, seen)
    depth = depth or 0
    seen  = seen or {}
    local t = type(v)

    if t == "string" then
        return ("%q"):format(v:sub(1, 180))
    elseif t ~= "table" then
        if t == "Instance" then return v:GetFullName() end
        return tostring(v)
    end

    if seen[v] then return "<cycle>" end
    if depth >= CONFIG.MaxDepth then return "<depth>" end
    seen[v] = true

    local parts, n = {}, 0
    for k, val in next, v do
        n += 1
        if n > CONFIG.MaxTableItems then
            parts[#parts + 1] = "..."
            break
        end
        local ks = type(k) == "string" and k or tostring(k)
        parts[#parts + 1] = ks .. "=" .. fmt(val, depth + 1, seen)
    end
    seen[v] = nil
    return "{" .. table.concat(parts, ", ") .. "}"
end

-- ══════════════════════════════════════════════════════════════════════
-- SHARED STATE  (declared before anything that reads it)
-- ══════════════════════════════════════════════════════════════════════

local remoteLog   = {}
local remoteCount = 0
local pendingPick = nil
local history     = {}
local doorMap     = setmetatable({}, { __mode = "k" })  -- ImageButton -> door index

-- ══════════════════════════════════════════════════════════════════════
-- UI  (plain Roblox API only — nothing here can fail on an executor)
-- ══════════════════════════════════════════════════════════════════════

-- kill a zombie panel left by a dead chunk, so a reload never stacks two
for _, prevGui in next, PlayerGui:GetChildren() do
    if prevGui.Name == "ForsakenDetector" then prevGui:Destroy() end
end

local gui = Instance.new("ScreenGui")
gui.Name           = "ForsakenDetector"
gui.ResetOnSpawn   = false
gui.IgnoreGuiInset = true
gui.DisplayOrder   = 9999
gui.Parent         = PlayerGui

local root = Instance.new("Frame")
root.Size                   = UDim2.fromOffset(CONFIG.Width, CONFIG.Height)
root.Position               = UDim2.new(0.5, -CONFIG.Width / 2, 0, 60)
root.BackgroundColor3       = Color3.fromRGB(16, 17, 22)
root.BackgroundTransparency = 0.05
root.BorderSizePixel        = 0
root.Active                 = true
root.Parent                 = gui

do
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 8)
    corner.Parent = root
    local stroke = Instance.new("UIStroke")
    stroke.Color        = Color3.fromRGB(58, 120, 200)
    stroke.Thickness    = 1
    stroke.Transparency = 0.35
    stroke.Parent       = root
end

local header = Instance.new("Frame")
header.Size             = UDim2.new(1, 0, 0, 32)
header.BackgroundColor3 = Color3.fromRGB(26, 28, 36)
header.BorderSizePixel  = 0
header.Parent           = root
do
    local hc = Instance.new("UICorner")
    hc.CornerRadius = UDim.new(0, 8)
    hc.Parent = header
end

local title = Instance.new("TextLabel")
title.Size                   = UDim2.new(0, 200, 1, 0)
title.Position               = UDim2.new(0, 12, 0, 0)
title.BackgroundTransparency = 1
title.Font                   = Enum.Font.GothamBold
title.TextSize               = 14
title.TextColor3             = Color3.fromRGB(220, 230, 245)
title.TextXAlignment         = Enum.TextXAlignment.Left
title.Text                   = "Forsaken Detector"
title.Parent                 = header

local status = Instance.new("TextLabel")
status.Size                   = UDim2.new(0, 250, 1, 0)
status.Position               = UDim2.new(1, -300, 0, 0)
status.BackgroundTransparency = 1
status.Font                   = Enum.Font.Gotham
status.TextSize               = 12
status.TextColor3             = Color3.fromRGB(130, 140, 160)
status.TextXAlignment         = Enum.TextXAlignment.Right
status.Text                   = "booting…"
status.Parent                 = header

local collapseBtn = Instance.new("TextButton")
collapseBtn.Size             = UDim2.fromOffset(26, 22)
collapseBtn.Position         = UDim2.new(1, -34, 0, 5)
collapseBtn.BackgroundColor3 = Color3.fromRGB(48, 50, 62)
collapseBtn.BorderSizePixel  = 0
collapseBtn.Font             = Enum.Font.GothamBold
collapseBtn.TextSize         = 13
collapseBtn.TextColor3       = Color3.fromRGB(220, 220, 230)
collapseBtn.Text             = "×"
collapseBtn.AutoButtonColor  = false
collapseBtn.Parent           = header
do
    local cc = Instance.new("UICorner")
    cc.CornerRadius = UDim.new(0, 4)
    cc.Parent = collapseBtn
end

local body = Instance.new("ScrollingFrame")
body.Size                   = UDim2.new(1, -16, 1, -36)
body.Position               = UDim2.new(0, 8, 0, 34)
body.BackgroundTransparency = 1
body.BorderSizePixel        = 0
body.ScrollBarThickness     = 4
body.ScrollBarImageColor3   = Color3.fromRGB(80, 90, 110)
body.CanvasSize             = UDim2.new()
body.AutomaticCanvasSize    = Enum.AutomaticSize.Y
body.Parent                 = root

local layout = Instance.new("UIListLayout")
layout.Padding   = UDim.new(0, 3)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent    = body

local order   = 0
local collapsed = false

local function addLine(text, color, size)
    local l = Instance.new("TextLabel")
    l.Size                   = UDim2.new(1, -10, 0, 0)
    l.AutomaticSize          = Enum.AutomaticSize.Y
    l.BackgroundTransparency = 1
    l.Font                   = Enum.Font.Code
    l.TextSize               = size or 12
    l.TextWrapped            = true
    l.TextXAlignment         = Enum.TextXAlignment.Left
    l.TextYAlignment         = Enum.TextYAlignment.Top
    l.TextColor3             = color or Color3.fromRGB(190, 198, 214)
    l.Text                   = text
    l.LayoutOrder            = order
    l.Parent                 = body
end

local function emit(text, color, size)
    order += 1
    addLine(text, color, size)
    print("[FD] " .. tostring(text))
end

local function clearBody()
    for _, c in next, body:GetChildren() do
        if c:IsA("TextLabel") then c:Destroy() end
    end
    order = 0
end

local function toggleBody()
    collapsed = not collapsed
    if collapsed then
        body.Visible = false
        root.Size = UDim2.fromOffset(CONFIG.Width, 32)
        status.Text = "collapsed | F2"
    else
        body.Visible = true
        root.Size = UDim2.fromOffset(CONFIG.Width, CONFIG.Height)
        status.Text = "watching…"
    end
end

do
    local dragging, dragStart, startPos
    header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, input.Position, root.Position
        end
    end)
    header.InputChanged:Connect(function(input)
        if not dragging then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch then
            local d = input.Position - dragStart
            root.Position = UDim2.new(
                startPos.X.Scale, startPos.X.Offset + d.X,
                startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end)
    header.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
end

collapseBtn.MouseButton1Click:Connect(toggleBody)

-- boot lines go up before any executor call is attempted
local function mark(b) return b and "ok" or "-" end

emit("Forsaken Detector  build " .. BUILD, Color3.fromRGB(120, 230, 150), 14)
emit(("executor: meta=%s conns=%s fire=%s  safeMode=%s"):format(
    mark(CAP.hookmetamethod or CAP.getrawmetatable),
    mark(CAP.getconnections), mark(CAP.firesignal),
    CONFIG.SafeMode and "on" or "OFF"),
    Color3.fromRGB(140, 148, 166))
status.Text = "watching…"

-- ══════════════════════════════════════════════════════════════════════
-- MATCHING HELPERS
-- ══════════════════════════════════════════════════════════════════════

local function matchesPattern(s)
    if type(s) ~= "string" then return false end
    local l = s:lower()
    for _, p in ipairs(CONFIG.Patterns) do
        if l:find(p, 1, true) then return true end
    end
    return false
end

local function matchesReward(s)
    if type(s) ~= "string" or #s == 0 then return false end
    local l = s:lower()
    for _, p in ipairs(CONFIG.RewardTokens) do
        if l:find(p, 1, true) then return true end
    end
    return false
end

local function dirColor(dir)
    if dir == "IN" then return Color3.fromRGB(120, 230, 150) end
    return Color3.fromRGB(170, 178, 196)
end

-- ══════════════════════════════════════════════════════════════════════
-- VISIBILITY / TREE WALK
-- ══════════════════════════════════════════════════════════════════════

local function visibleChain(inst)
    local cur = inst
    while cur and cur ~= game do
        if cur:IsA("GuiObject") then
            if cur.Visible == false then return false end
            if cur.Size.X.Offset == 0 and cur.Size.X.Scale == 0 then return false end
        elseif cur:IsA("LayerCollector") then
            if cur.Enabled == false then return false end
        end
        cur = cur.Parent
    end
    return true
end

local function hidden(inst)
    local cur = inst
    while cur and cur ~= game do
        if cur:IsA("GuiObject") then
            if cur.Visible == false then return true end
            if cur.Transparency >= 0.99 then return true end
            if cur.Size.X.Offset == 0 and cur.Size.X.Scale == 0 then return true end
        elseif cur:IsA("LayerCollector") then
            if cur.Enabled == false then return true end
        end
        cur = cur.Parent
    end
    if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
        if inst.TextTransparency >= 0.99 then return true end
    end
    return false
end

local function doorIndexOf(inst)
    local mapped = doorMap[inst]
    if mapped then return mapped end

    local cur, guard = inst, 0
    while cur and cur ~= game and guard < 64 do
        guard += 1

        -- authoritative: the door carries its own index
        local ok, pick = pcall(function() return cur:GetAttribute("PickDoor") end)
        if ok and type(pick) == "number" and pick >= 1 and pick <= 3 then
            return math.floor(pick)
        end

        local n = (cur.Name or ""):lower():gsub("%s+", "")
        for idx, spellings in next, CONFIG.DoorLabels do
            for _, s in ipairs(spellings) do
                if n == s then return idx end
            end
        end
        cur = cur.Parent
    end
    return nil
end

local function dumpTree(rootInst)
    local out, meta, seen = {}, {}, 0
    local stack = { { rootInst, 0, nil } }

    while #stack > 0 do
        local frame = table.remove(stack)
        local inst, depth, door = frame[1], frame[2], frame[3]
        seen += 1
        if seen > CONFIG.MaxNodes then break end

        local own = doorIndexOf(inst)
        if own then door = own end

        local isHidden = hidden(inst)
        local path = inst:GetFullName()

        local okA, attrs = pcall(function() return inst:GetAttributes() end)
        if okA and attrs then
            for k, v in next, attrs do
                local key = tostring(k)
                out[#out + 1] = {
                    path = path .. "#" .. key, value = fmt(v),
                    kind = "attr", hidden = isHidden, door = door, key = key,
                }
                if key == "PickDoor" and type(v) == "number" then
                    local d = math.floor(v)
                    if d >= 1 and d <= 3 then
                        meta[d] = meta[d] or {}
                        meta[d].pick = d
                    end
                end
            end
        end

        if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
            if inst.Text and #inst.Text > 0 then
                out[#out + 1] = {
                    path = path, value = inst.Text, kind = "text",
                    hidden = isHidden, door = door, key = inst.Name,
                }
                if inst.Name == "DoorLabel" and door then
                    meta[door] = meta[door] or {}
                    meta[door].label = inst.Text
                end
            end
        end

        if CONFIG.ShowImages and (inst:IsA("ImageLabel") or inst:IsA("ImageButton")) then
            if inst.Image and #inst.Image > 0 then
                out[#out + 1] = {
                    path = path, value = inst.Image, kind = "image",
                    hidden = isHidden, door = door, key = inst.Name,
                }
            end
        end

        if inst:IsA("ValueBase") then
            local okV, v = pcall(function() return inst.Value end)
            if okV then
                out[#out + 1] = {
                    path = path, value = fmt(v), kind = "value",
                    hidden = isHidden, door = door, key = inst.Name,
                }
            end
        end

        if depth < CONFIG.MaxDepth then
            local okC, kids = pcall(function() return inst:GetChildren() end)
            if okC then
                for _, c in next, kids do
                    stack[#stack + 1] = { c, depth + 1, door }
                end
            end
        end
    end

    return out, meta
end

-- ══════════════════════════════════════════════════════════════════════
-- REPLICATED STATE
-- ══════════════════════════════════════════════════════════════════════

local function scanState()
    local lines = {}

    local ok, attrs = pcall(function() return LP:GetAttributes() end)
    if ok and attrs then
        for k, v in next, attrs do
            lines[#lines + 1] = ("Player#%s = %s"):format(k, fmt(v))
        end
    end

    local counted = 0
    for _, d in next, RS:GetDescendants() do
        if counted > 400 then break end
        if matchesPattern(d.Name) then
            counted += 1
            local parts = {}
            local okA, a = pcall(function() return d:GetAttributes() end)
            if okA and a then
                for k, v in next, a do
                    parts[#parts + 1] = k .. "=" .. fmt(v)
                end
            end
            if d:IsA("ValueBase") then
                local okV, v = pcall(function() return d.Value end)
                if okV then parts[#parts + 1] = "Value=" .. fmt(v) end
            end
            if #parts > 0 then
                lines[#lines + 1] = d.Name .. " {" .. table.concat(parts, ", ") .. "}"
            end
        end
    end

    return lines
end

-- ══════════════════════════════════════════════════════════════════════
-- DOOR SCREEN DETECTION  (three independent strategies)
-- ══════════════════════════════════════════════════════════════════════

local function byPattern()
    for _, d in next, PlayerGui:GetChildren() do
        if d:IsA("ScreenGui") and d.Enabled and matchesPattern(d.Name) then
            return d
        end
    end
    for _, d in next, PlayerGui:GetDescendants() do
        if d:IsA("Frame") and matchesPattern(d.Name) and visibleChain(d) then
            local s = d.AbsoluteSize
            if s.X > 200 and s.Y > 200 then return d end
        end
    end
    return nil
end

local function byLabels()
    for _, sg in next, PlayerGui:GetChildren() do
        if sg:IsA("ScreenGui") and sg.Enabled then
            local n = 0
            for _, c in next, sg:GetDescendants() do
                if c:IsA("TextButton") or c:IsA("TextLabel") then
                    local t = (c.Text or ""):lower():gsub("%s+", "")
                    if t == "i" or t == "ii" or t == "iii" then n += 1 end
                end
            end
            if n >= 3 then return sg end
        end
    end
    return nil
end

-- The door UI: three image buttons carrying one asset id, side by side.
-- Survives any renaming and any localisation. Fills doorMap by X order.
local function byImages()
    for _, sg in next, PlayerGui:GetChildren() do
        if sg:IsA("ScreenGui") and sg.Enabled then
            local groups = {}
            for _, c in next, sg:GetDescendants() do
                if c:IsA("ImageButton") and c.Visible and c.Image and #c.Image > 0 then
                    local list = groups[c.Image]
                    if not list then list = {}; groups[c.Image] = list end
                    list[#list + 1] = c
                end
            end
            for _, list in next, groups do
                if #list >= 3 then
                    table.sort(list, function(a, b)
                        return a.AbsolutePosition.X < b.AbsolutePosition.X
                    end)
                    local distinct, lastX = 0, nil
                    for _, b in ipairs(list) do
                        local x = math.floor(b.AbsolutePosition.X / 20)
                        if x ~= lastX then distinct += 1; lastX = x end
                    end
                    if distinct >= 3 then
                        for i = 1, math.min(3, #list) do
                            doorMap[list[i]] = i
                        end
                        return sg
                    end
                end
            end
        end
    end
    return nil
end

local foundBy = "none"

local function findDoorScreen()
    local s = byPattern()
    if s then foundBy = "name" return s end

    s = byLabels()
    if s then foundBy = "labels" return s end

    s = byImages()
    if s then foundBy = "images" return s end

    foundBy = "none"
    return nil
end

-- ══════════════════════════════════════════════════════════════════════
-- ANALYSIS / RENDER
-- ══════════════════════════════════════════════════════════════════════

local function isNoiseKey(key)
    if type(key) ~= "string" then return false end
    return CONFIG.IgnoreAttrs[key:lower()] == true
end

local function analyse(screen)
    local findings, meta = dumpTree(screen)
    local buckets  = { [1] = {}, [2] = {}, [3] = {} }
    local unscoped = {}
    local hits     = 0

    for _, f in ipairs(findings) do
        local reward     = matchesReward(f.value)
        local hiddenText = f.kind == "text" and f.hidden and #f.value > 0
        local noise      = f.kind == "attr" and isNoiseKey(f.key)

        -- an attribute only counts when its value names a reward; a hidden
        -- text node always counts. Everything else is cosmetic churn.
        if (reward or hiddenText) and (not noise or reward) then
            hits += 1
            local bucket = f.door and buckets[f.door] or unscoped
            bucket[#bucket + 1] = f
        end
    end

    return findings, buckets, unscoped, hits, meta
end

local ROMAN = { "I", "II", "III" }

local function render(screen, findings, buckets, unscoped, hits, stateLines, forced, meta)
    clearBody()

    emit((forced and "FORCED DUMP: " or "screen: ") .. screen:GetFullName(),
        Color3.fromRGB(120, 190, 255))
    emit(("matched by %s | nodes %d | flagged %d"):format(foundBy, #findings, hits),
        Color3.fromRGB(140, 148, 166))

    -- every door the client actually exposes, with its own declared index
    local anyDoor, anyPayout = false, false
    for idx = 1, 3 do
        local m = meta and meta[idx]
        local b = buckets[idx] or {}
        if m or #b > 0 then
            anyDoor = true
            local head = ("DOOR %s"):format(ROMAN[idx])
            if m and m.pick then head = head .. ("   pick=%d"):format(m.pick) end
            if m and m.label then head = head .. ("   label=%s"):format(m.label) end
            emit(head, Color3.fromRGB(255, 205, 90), 13)

            if #b == 0 then
                emit("   no payout field on this door", Color3.fromRGB(140, 148, 166))
            else
                for _, f in ipairs(b) do
                    local tag = f.hidden and "  [hidden]" or ""
                    emit(("   %s: %s%s"):format(f.kind, f.value, tag),
                        f.hidden and Color3.fromRGB(255, 130, 130) or Color3.fromRGB(200, 210, 225))
                    if matchesReward(f.value) then anyPayout = true end
                end
            end
        end
    end

    if #unscoped > 0 then
        emit("UNSCOPED", Color3.fromRGB(255, 205, 90))
        local cap = math.min(#unscoped, 20)
        for i = 1, cap do
            local f = unscoped[i]
            local tag = f.hidden and "  [hidden]" or ""
            emit(("   %s: %s%s"):format(f.kind, f.value, tag),
                f.hidden and Color3.fromRGB(255, 130, 130) or Color3.fromRGB(200, 210, 225))
            if matchesReward(f.value) then anyPayout = true end
        end
        if #unscoped > cap then
            emit(("   ... %d more"):format(#unscoped - cap), Color3.fromRGB(140, 148, 166))
        end
    end

    emit("")
    if anyPayout then
        emit("FOUND — a door names a payout. Open that one.",
            Color3.fromRGB(120, 230, 150), 14)
    elseif anyDoor then
        emit("no payout attached to any door.", Color3.fromRGB(255, 150, 110), 14)
        emit("Doors expose only their index — the roll happens server-side", Color3.fromRGB(190, 198, 214))
        emit("on click. Nothing here predicts it.", Color3.fromRGB(190, 198, 214))
    else
        emit("this screen holds no doors.", Color3.fromRGB(255, 150, 110))
        emit("Open the gift picker, or press F3 on the screen that has it.",
            Color3.fromRGB(170, 178, 196))
    end

    if #stateLines > 0 then
        emit("")
        emit("state", Color3.fromRGB(120, 190, 255))
        for i = 1, math.min(#stateLines, 20) do
            emit("   " .. stateLines[i], Color3.fromRGB(170, 178, 196))
        end
    end

    if #history > 0 then
        emit("")
        emit("opens", Color3.fromRGB(120, 190, 255))
        for i = math.max(1, #history - 9), #history do
            local h = history[i]
            emit(("   door %d -> %s"):format(h.door or 0, h.payout),
                Color3.fromRGB(170, 178, 196))
        end
    end

    if #remoteLog > 0 then
        emit("")
        emit(("traffic (last %d)"):format(math.min(#remoteLog, 8)),
            Color3.fromRGB(120, 190, 255))
        for i = math.max(1, #remoteLog - 7), #remoteLog do
            local r = remoteLog[i]
            emit(("   %s %s %s"):format(r.dir, r.name, fmt(r.args)), dirColor(r.dir))
        end
    end
end

-- ══════════════════════════════════════════════════════════════════════
-- AUTO-PICK
-- ══════════════════════════════════════════════════════════════════════

local autoPickedFor = nil

local function tryAutoPick(screen, buckets)
    if not CONFIG.AutoPick then return end
    if autoPickedFor == screen then return end

    local best, bestScore = nil, 0
    for idx = 1, 3 do
        local score = 0
        for _, f in ipairs(buckets[idx] or {}) do
            local v = f.value:lower()
            if v:find("ticket", 1, true) or v:find("билет", 1, true) then score += 100 end
            if v:find("golden", 1, true) then score += 50 end
        end
        if score > bestScore then best, bestScore = idx, score end
    end
    if not best then return end

    for inst, idx in next, doorMap do
        if idx == best and (inst:IsA("TextButton") or inst:IsA("ImageButton")) then
            autoPickedFor = screen
            emit(("AUTO-PICK -> door %d"):format(best), Color3.fromRGB(120, 230, 150))
            task.wait(CONFIG.AutoPickDelay)
            local ok = pcall(function()
                if CAP.firesignal then
                    firesignal(inst.MouseButton1Click)
                elseif CAP.getconnections then
                    for _, conn in next, getconnections(inst.MouseButton1Click) do
                        conn:Fire()
                    end
                end
            end)
            if not ok then emit("AUTO-PICK: executor refused", Color3.fromRGB(255, 120, 120)) end
            return
        end
    end
end

-- ══════════════════════════════════════════════════════════════════════
-- REMOTE CAPTURE  (installed later, after the UI is on screen)
-- ══════════════════════════════════════════════════════════════════════

local function pushRemote(dir, name, method, args)
    remoteCount += 1
    table.insert(remoteLog, { t = os.clock(), dir = dir, name = name, method = method, args = args })
    while #remoteLog > CONFIG.HistorySize do
        table.remove(remoteLog, 1)
    end
end

-- Passive observer. Adds a listener beside the game's own; it never
-- disables anything. The earlier build called conn:Disable(), which
-- detached the client's real handlers and left the game unable to answer
-- the server — that is what dropped the connection.
local observed = setmetatable({}, { __mode = "k" })

local function observe(signal, dir, owner, method)
    if observed[signal] then return end
    observed[signal] = true
    local ok = pcall(function()
        signal:Connect(function(...)
            pcall(pushRemote, dir, owner:GetFullName(), method, { ... })
        end)
    end)
    if not ok then observed[signal] = nil end
end

local function wireTree(container)
    for _, d in next, container:GetDescendants() do
        if d:IsA("RemoteEvent") then
            observe(d.OnClientEvent, "IN", d, "OnClientEvent")
        elseif d:IsA("RemoteFunction") then
            observe(d.OnClientInvoke, "IN", d, "OnClientInvoke")
        end
    end
end

local function installNamecallHook()
    if not CAP.getnamecallmethod then
        error("executor has no getnamecallmethod", 0)
    end

    -- grab the original before installing anything; if this is nil there is
    -- nothing to chain to and installing a hook would stack recursion
    local mt, orig
    if CAP.getrawmetatable then
        local okMt, m = pcall(getrawmetatable, game)
        if okMt and type(m) == "table" then
            mt = m
            local okG, val = pcall(function() return m.__namecall end)
            if okG and type(val) == "function" then orig = val end
            if not orig then
                local okR, raw = pcall(rawget, m, "__namecall")
                if okR and type(raw) == "function" then orig = raw end
            end
        end
    end
    if type(orig) ~= "function" then
        error("original __namecall not reachable", 0)
    end

    local handler = function(self, ...)
        local method = getnamecallmethod()
        if method == "FireServer" or method == "InvokeServer" then
            local args = { ... }
            pcall(pushRemote, "OUT", self:GetFullName(), method, args)
            if #args >= 1 and type(args[1]) == "number"
            and args[1] >= 1 and args[1] <= 3 then
                pendingPick = args[1]
            end
        end
        return orig(self, ...)
    end

    local function wrap(fn)
        if CAP.newcclosure then
            local ok, w = pcall(newcclosure, fn)
            if ok then return w end
        end
        return fn
    end

    if CAP.hookmetamethod then
        local ok, res = pcall(hookmetamethod, game, "__namecall", wrap(handler))
        if ok then return end
        -- fall through to rawset path on executor-specific refusal
    end

    if not mt then error("cannot reach the game metatable", 0) end
    if CAP.setreadonly then pcall(setreadonly, mt, false) end
    local okSet = pcall(rawset, mt, "__namecall", wrap(handler))
    if CAP.setreadonly then pcall(setreadonly, mt, true) end
    if not okSet then error("rawset on the game metatable was refused", 0) end
end

-- ══════════════════════════════════════════════════════════════════════
-- STAGED INSTALL  — each step isolated, each step reported
-- ══════════════════════════════════════════════════════════════════════

local function stage(name, fn)
    local ok, err = pcall(fn)
    if ok then
        emit(("  %s: ok"):format(name), Color3.fromRGB(120, 200, 140))
    else
        emit(("  %s: FAIL — %s"):format(name, tostring(err)), Color3.fromRGB(255, 120, 120))
        warn(("[FD] %s: %s"):format(name, tostring(err)))
    end
    return ok
end

if not CONFIG.SafeMode then
    stage("namecall hook", installNamecallHook)
else
    emit("  namecall hook: skipped (SafeMode)", Color3.fromRGB(140, 148, 166))
end

stage("incoming observe", function()
    wireTree(RS)
    wireTree(game:GetService("Workspace"))
end)

stage("late observe", function()
    RS.DescendantAdded:Connect(function(d)
        task.defer(function()
            pcall(function()
                if d:IsA("RemoteEvent") then
                    observe(d.OnClientEvent, "IN", d, "OnClientEvent")
                elseif d:IsA("RemoteFunction") then
                    observe(d.OnClientInvoke, "IN", d, "OnClientInvoke")
                end
            end)
        end)
    end)
end)

-- ══════════════════════════════════════════════════════════════════════
-- HOTKEYS  (F3 works with zero executor support)
-- ══════════════════════════════════════════════════════════════════════

local function forcedDump()
    local best, bestArea = nil, 0
    for _, d in next, PlayerGui:GetChildren() do
        if d:IsA("ScreenGui") and d.Enabled and visibleChain(d) then
            local area = 0
            for _, c in next, d:GetDescendants() do
                if c:IsA("GuiObject") and c.Visible then
                    local s = c.AbsoluteSize
                    if s.X * s.Y > area then area = s.X * s.Y end
                end
            end
            if area > bestArea then best, bestArea = d, area end
        end
    end
    if not best then
        clearBody()
        emit("F3: no enabled ScreenGui found.", Color3.fromRGB(255, 120, 120))
        return
    end
    local findings, buckets, unscoped, hits, meta = analyse(best)
    render(best, findings, buckets, unscoped, hits, scanState(), true, meta)
    status.Text = "forced dump"
end

do
    local UIS = game:GetService("UserInputService")
    UIS.InputBegan:Connect(function(input, processed)
        if processed then return end
        if input.KeyCode == Enum.KeyCode.F2 then
            toggleBody()
        elseif input.KeyCode == Enum.KeyCode.F3 then
            local ok, err = pcall(forcedDump)
            if not ok then warn("[FD] F3: " .. tostring(err)) end
        end
    end)
end

-- ══════════════════════════════════════════════════════════════════════
-- MAIN LOOP
-- ══════════════════════════════════════════════════════════════════════

local lastSignature, lastRender = nil, 0

task.spawn(function()
    while G.ForsakenDetectorLoaded do
        local ok, err = pcall(function()
            local screen = findDoorScreen()
            if not screen then
                lastSignature = nil
                status.Text = "watching…  F3 dump"
                return
            end

            local sig = screen:GetFullName() .. "#" .. tostring(#screen:GetDescendants())
            if sig == lastSignature then return end
            if os.clock() - lastRender < 0.5 then return end

            lastSignature = sig
            lastRender    = os.clock()

            status.Text = "doors found (" .. foundBy .. ")"
            local findings, buckets, unscoped, hits, meta = analyse(screen)
            render(screen, findings, buckets, unscoped, hits, scanState(), false, meta)
            tryAutoPick(screen, buckets)
        end)
        if not ok then warn("[FD] loop: " .. tostring(err)) end
        task.wait(CONFIG.PollInterval)
    end
end)

-- door -> payout history
task.spawn(function()
    local seenCount = 0
    while G.ForsakenDetectorLoaded do
        if #remoteLog > seenCount then
            for i = seenCount + 1, #remoteLog do
                local r = remoteLog[i]
                if r.dir == "IN" and pendingPick then
                    local s = fmt(r.args)
                    local l = s:lower()
                    if l:find("candy", 1, true) or l:find("cane", 1, true)
                    or l:find("ticket", 1, true) then
                        history[#history + 1] = { door = pendingPick, payout = s }
                        if #history > 50 then table.remove(history, 1) end
                        pendingPick = nil
                    end
                end
            end
            seenCount = #remoteLog
        end
        task.wait(0.25)
    end
end)

G.ForsakenDetectorUnload = function()
    G.ForsakenDetectorLoaded = false
    if gui and gui.Parent then gui:Destroy() end
    print("[FD] unloaded")
end
