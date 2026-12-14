--[[
    Forsaken Detector — gift door contents inspector  (lobby / battle pass)
    ------------------------------------------------------------------
    Scope: the Spectre Express pass gift screen — the three presents
    labelled I / II / III. The only payouts on those doors are candy
    canes and the Golden Ticket, so the panel is built around exactly
    those two outcomes.

    Load from an executor while sitting in the lobby. Two ways to drive it:

      · passive  — it watches PlayerGui for the door screen and dumps it
      · manual   — F3 dumps whatever ScreenGui you are looking at, no
                   name matching required (use this when patterns miss)

    What it reports, in order:
      1. Every text, image, attribute and ValueBase inside the door
         screen — including objects with Visible=false, Transparency>=0.99
         or zero size, which is where a pre-rolled payout would sit.
      2. The pass state replicated to you: your own Player attributes and
         the pass/gift containers in ReplicatedStorage.
      3. Live remote traffic — what leaves on click and what comes back.
      4. A door→payout history, built from your own opens, so a fixed
         layout (if one exists) becomes visible after a few runs.

    Everything tunable lives in CONFIG. Edit, do not rewrite.
]]

if getgenv().ForsakenDetectorLoaded then
    warn("[FD] already loaded — getgenv().ForsakenDetectorUnload() first")
    return
end
getgenv().ForsakenDetectorLoaded = true

-- ══════════════════════════════════════════════════════════════════════
-- CONFIG
-- ══════════════════════════════════════════════════════════════════════

local CONFIG = {
    PollInterval  = 0.20,   -- seconds between door-screen scans
    MaxNodes      = 4000,   -- hard ceiling on instances walked per dump
    MaxDepth      = 10,     -- tree depth ceiling
    MaxTableItems = 80,     -- items printed per table in remote logs
    HistorySize   = 400,    -- remote log ring buffer
    AutoPick      = false,  -- fires the door scored as holding a ticket
    AutoPickDelay = 0.35,   -- settle time before auto-pick fires
    ShowImages    = true,   -- surface Image asset ids too

    -- Door-screen container names. The pass UI is the whole target now,
    -- so "pass" belongs here. If the panel stays empty while the doors are
    -- on screen, press F3 instead of editing this list.
    Patterns = {
        "pass", "gift", "present", "door", "spectre", "express",
        "carriage", "reward", "ticket", "lucky", "roll", "respin",
    },

    -- The only two payouts on these doors. Kept narrow on purpose: a wide
    -- vocabulary turns every decorative label into a false hit.
    RewardTokens = {
        "ticket", "golden", "candy", "cane", "билет", "конфет",
    },

    -- Door label spellings, used to bind a payout blob to a door index.
    DoorLabels = {
        [1] = { "1", "i", "one", "door1", "gift1", "present1" },
        [2] = { "2", "ii", "two", "door2", "gift2", "present2" },
        [3] = { "3", "iii", "three", "door3", "gift3", "present3" },
    },
}

-- ══════════════════════════════════════════════════════════════════════
-- SERVICES / GUARDS
-- ══════════════════════════════════════════════════════════════════════

local Players      = game:GetService("Players")
local RS           = game:GetService("ReplicatedStorage")
local LP           = Players.LocalPlayer
local PlayerGui    = LP:WaitForChild("PlayerGui")

local ENV = (getfenv and getfenv()) or _G
local has = function(fn) return type(ENV[fn]) == "function" end

-- ══════════════════════════════════════════════════════════════════════
-- SERIALIZER
-- ══════════════════════════════════════════════════════════════════════

local function fmt(v, depth, seen)
    depth = depth or 0
    seen  = seen or {}
    local t = type(v)

    if t == "string" then
        return ("%q"):format(v:sub(1, 200))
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
-- OVERLAY
-- ══════════════════════════════════════════════════════════════════════

local gui = Instance.new("ScreenGui")
gui.Name           = "ForsakenDetector"
gui.ResetOnSpawn   = false
gui.IgnoreGuiInset = true
gui.DisplayOrder   = 9999
gui.Parent         = PlayerGui

local root = Instance.new("Frame")
root.Size                    = UDim2.fromOffset(600, 420)
root.Position                = UDim2.new(0, 24, 0.5, -210)
root.BackgroundColor3        = Color3.fromRGB(16, 17, 22)
root.BackgroundTransparency  = 0.06
root.BorderSizePixel         = 0
root.Active                  = true
root.Parent                  = gui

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
header.Size             = UDim2.new(1, 0, 0, 34)
header.BackgroundColor3 = Color3.fromRGB(26, 28, 36)
header.BorderSizePixel  = 0
header.Parent           = root
do
    local hc = Instance.new("UICorner")
    hc.CornerRadius = UDim.new(0, 8)
    hc.Parent = header
end

local title = Instance.new("TextLabel")
title.Size                   = UDim2.new(0, 240, 1, 0)
title.Position               = UDim2.new(0, 12, 0, 0)
title.BackgroundTransparency = 1
title.Font                   = Enum.Font.GothamBold
title.TextSize               = 14
title.TextColor3             = Color3.fromRGB(220, 230, 245)
title.TextXAlignment         = Enum.TextXAlignment.Left
title.Text                   = "Forsaken Detector"
title.Parent                 = header

local status = Instance.new("TextLabel")
status.Size                   = UDim2.new(0, 150, 1, 0)
status.Position               = UDim2.new(1, -215, 0, 0)
status.BackgroundTransparency = 1
status.Font                   = Enum.Font.Gotham
status.TextSize               = 12
status.TextColor3             = Color3.fromRGB(130, 140, 160)
status.TextXAlignment         = Enum.TextXAlignment.Right
status.Text                   = "F2 collapse | F3 dump"
status.Parent                 = header

local collapseBtn = Instance.new("TextButton")
collapseBtn.Size             = UDim2.fromOffset(26, 22)
collapseBtn.Position         = UDim2.new(1, -34, 0, 6)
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
body.Size                = UDim2.new(1, -16, 1, -44)
body.Position            = UDim2.new(0, 8, 0, 38)
body.BackgroundTransparency = 1
body.BorderSizePixel     = 0
body.ScrollBarThickness  = 4
body.ScrollBarImageColor3 = Color3.fromRGB(80, 90, 110)
body.CanvasSize          = UDim2.new()
body.AutomaticCanvasSize = Enum.AutomaticSize.Y
body.Parent              = root

local layout = Instance.new("UIListLayout")
layout.Padding   = UDim.new(0, 4)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent    = body

local order = 0

local function addLine(text, color)
    local l = Instance.new("TextLabel")
    l.Size                   = UDim2.new(1, -8, 0, 0)
    l.AutomaticSize          = Enum.AutomaticSize.Y
    l.BackgroundTransparency = 1
    l.Font                   = Enum.Font.Code
    l.TextSize               = 12
    l.TextWrapped            = true
    l.TextXAlignment         = Enum.TextXAlignment.Left
    l.TextYAlignment         = Enum.TextYAlignment.Top
    l.TextColor3             = color or Color3.fromRGB(190, 198, 214)
    l.Text                   = text
    l.LayoutOrder            = order
    l.Parent                 = body
end

local function emit(text, color)
    order += 1
    addLine(text, color)
end

local function clearBody()
    for _, c in next, body:GetChildren() do
        if c:IsA("TextLabel") then c:Destroy() end
    end
    order = 0
end

local function toggleBody()
    local c = not body.Visible
    body.Visible = c
    root.Size = c and UDim2.fromOffset(600, 420) or UDim2.fromOffset(600, 34)
end

-- drag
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

-- ══════════════════════════════════════════════════════════════════════
-- BOOT REPORT  (emitted before any hooking, so the panel is never blank)
-- ══════════════════════════════════════════════════════════════════════

local CAP = {
    getrawmetatable = has("getrawmetatable"),
    setreadonly     = has("setreadonly"),
    newcclosure     = has("newcclosure"),
    getnamecallmethod = has("getnamecallmethod"),
    getconnections  = has("getconnections"),
    firesignal      = has("firesignal"),
}

local function mark(b) return b and "ok" or "MISSING" end

emit("Forsaken Detector armed (lobby / pass doors).", Color3.fromRGB(120, 230, 150))
emit(("hooks: meta=%s namecall=%s conns=%s firesignal=%s"):format(
    mark(CAP.getrawmetatable), mark(CAP.getnamecallmethod),
    mark(CAP.getconnections), mark(CAP.firesignal)),
    Color3.fromRGB(150, 158, 176))
emit("Open the three presents. F2 collapse | F3 force-dump.",
    Color3.fromRGB(200, 210, 225))

local function report(err, where)
    emit(("FAIL %s: %s"):format(where, tostring(err)), Color3.fromRGB(255, 120, 120))
    warn(("[FD] %s: %s"):format(where, tostring(err)))
end

-- ══════════════════════════════════════════════════════════════════════
-- REMOTE CAPTURE
-- ══════════════════════════════════════════════════════════════════════

local remoteLog    = {}
local remoteCount  = 0
local pendingPick  = nil      -- door index the user just clicked
local history      = {}       -- { door = n, payout = "..." }

local function pushRemote(dir, name, method, args)
    remoteCount += 1
    table.insert(remoteLog, {
        t = os.clock(), dir = dir, name = name, method = method, args = args,
    })
    while #remoteLog > CONFIG.HistorySize do
        table.remove(remoteLog, 1)
    end
end

if CAP.getrawmetatable and CAP.getnamecallmethod then
    local okHook, hookErr = pcall(function()
        local mt  = getrawmetatable(game)
        local old = mt.__namecall
        if CAP.setreadonly then setreadonly(mt, false) end
        mt.__namecall = newcclosure(function(self, ...)
            local method = getnamecallmethod()
            if method == "FireServer" or method == "InvokeServer" then
                local args = { ... }
                pcall(pushRemote, "OUT", self:GetFullName(), method, args)
                if #args >= 1 and type(args[1]) == "number"
                and args[1] >= 1 and args[1] <= 3 then
                    pendingPick = args[1]
                end
            end
            return old(self, ...)
        end)
        if CAP.setreadonly then setreadonly(mt, true) end
    end)
    if not okHook then report(hookErr, "namecall hook") end
else
    emit("namecall hook skipped — executor lacks the metamethod API.",
        Color3.fromRGB(255, 205, 90))
end

local wrapped = setmetatable({}, { __mode = "k" })

local function rewire(signal, dir, owner, method)
    if not has("getconnections") then return end
    local ok, conns = pcall(getconnections, signal)
    if not ok or not conns then return end
    if #conns > 64 then return end
    for _, c in next, conns do
        local fn = c.Function
        if fn and not wrapped[fn] then
            wrapped[fn] = true
            pcall(function() c:Disable() end)
            signal:Connect(function(...)
                pcall(pushRemote, dir, owner:GetFullName(), method, { ... })
                return fn(...)
            end)
        end
    end
end

local function wireRemotes(rootInst)
    for _, d in next, rootInst:GetDescendants() do
        if d:IsA("RemoteEvent") then
            rewire(d.OnClientEvent, "IN", d, "OnClientEvent")
        elseif d:IsA("RemoteFunction") then
            rewire(d.OnClientInvoke, "IN", d, "OnClientInvoke")
        end
    end
end

do
    local okWire, wireErr = pcall(function()
        wireRemotes(RS)
        wireRemotes(game:GetService("Workspace"))
    end)
    if not okWire then report(wireErr, "initial remote wire") end

    RS.DescendantAdded:Connect(function(d)
        task.defer(function()
            local ok, err = pcall(function()
                if d:IsA("RemoteEvent") then
                    rewire(d.OnClientEvent, "IN", d, "OnClientEvent")
                elseif d:IsA("RemoteFunction") then
                    rewire(d.OnClientInvoke, "IN", d, "OnClientInvoke")
                end
            end)
            if not ok then warn("[FD] late wire: " .. tostring(err)) end
        end)
    end)
end

-- ══════════════════════════════════════════════════════════════════════
-- MATCHING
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

-- A node is "hidden" when it exists on screen but is not readable:
-- invisible ancestor, fully transparent, zero size, or invisible text.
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
    local cur, guard = inst, 0
    while cur and cur ~= game and guard < 64 do
        guard += 1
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
    local out  = {}
    local seen = 0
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
                out[#out + 1] = {
                    path = path .. "#" .. tostring(k), value = fmt(v),
                    kind = "attr", hidden = isHidden, door = door,
                }
            end
        end

        if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
            if inst.Text and #inst.Text > 0 then
                out[#out + 1] = {
                    path = path, value = inst.Text, kind = "text",
                    hidden = isHidden, door = door,
                }
            end
        end

        if CONFIG.ShowImages and (inst:IsA("ImageLabel") or inst:IsA("ImageButton")) then
            if inst.Image and #inst.Image > 0 then
                out[#out + 1] = {
                    path = path, value = inst.Image, kind = "image",
                    hidden = isHidden, door = door,
                }
            end
        end

        if inst:IsA("ValueBase") then
            local okV, v = pcall(function() return inst.Value end)
            if okV then
                out[#out + 1] = {
                    path = path, value = fmt(v), kind = "value",
                    hidden = isHidden, door = door,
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

    return out
end

-- ══════════════════════════════════════════════════════════════════════
-- STATE SCAN  (player attributes + replicated pass containers)
-- ══════════════════════════════════════════════════════════════════════

local function scanState()
    local lines = {}

    local ok, attrs = pcall(function() return LP:GetAttributes() end)
    if ok and attrs then
        for k, v in next, attrs do
            lines[#lines + 1] = ("LocalPlayer#%s = %s"):format(k, fmt(v))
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
                lines[#lines + 1] = d:GetFullName() .. " {" .. table.concat(parts, ", ") .. "}"
            end
        end
    end

    return lines
end

-- ══════════════════════════════════════════════════════════════════════
-- DOOR SCREEN DETECTION
-- ══════════════════════════════════════════════════════════════════════

local function findDoorScreen()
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

    -- three sibling labels reading I / II / III
    for _, guiObj in next, PlayerGui:GetChildren() do
        if guiObj:IsA("ScreenGui") and guiObj.Enabled then
            local n = 0
            for _, c in next, guiObj:GetDescendants() do
                if c:IsA("TextButton") or c:IsA("TextLabel") then
                    local t = (c.Text or ""):lower():gsub("%s+", "")
                    if t == "i" or t == "ii" or t == "iii" then n += 1 end
                end
            end
            if n >= 3 then return guiObj end
        end
    end

    return nil
end

-- ══════════════════════════════════════════════════════════════════════
-- ANALYSIS / RENDER
-- ══════════════════════════════════════════════════════════════════════

local function analyse(screen)
    local findings = dumpTree(screen)
    local buckets  = { [1] = {}, [2] = {}, [3] = {} }
    local unscoped = {}
    local hits     = 0

    for _, f in ipairs(findings) do
        local interesting = matchesReward(f.value)
        local suspicious  = f.hidden and f.kind ~= "image" and #f.value > 0
        if interesting or suspicious then
            hits += 1
            local bucket = f.door and buckets[f.door] or unscoped
            bucket[#bucket + 1] = f
        end
    end

    return findings, buckets, unscoped, hits
end

local function render(screen, findings, buckets, unscoped, hits, stateLines, forced)
    clearBody()

    emit((forced and "FORCED DUMP: " or "door screen: ") .. screen:GetFullName(),
        Color3.fromRGB(120, 190, 255))
    emit(("nodes scanned %d | flagged %d"):format(#findings, hits),
        Color3.fromRGB(150, 158, 176))

    local names   = { "DOOR I", "DOOR II", "DOOR III" }
    local anyDoor = false

    for idx = 1, 3 do
        local b = buckets[idx]
        if b and #b > 0 then
            anyDoor = true
            emit(names[idx], Color3.fromRGB(255, 205, 90))
            for _, f in ipairs(b) do
                local tag = f.hidden and " [hidden]" or ""
                emit(("  %s: %s%s"):format(f.kind, f.value, tag),
                    f.hidden and Color3.fromRGB(255, 130, 130) or Color3.fromRGB(200, 210, 225))
            end
        end
    end

    if #unscoped > 0 then
        emit("UNSCOPED (not bound to a door)", Color3.fromRGB(255, 205, 90))
        local cap = math.min(#unscoped, 40)
        for i = 1, cap do
            local f = unscoped[i]
            local tag = f.hidden and " [hidden]" or ""
            emit(("  %s: %s%s"):format(f.kind, f.value, tag),
                f.hidden and Color3.fromRGB(255, 130, 130) or Color3.fromRGB(200, 210, 225))
        end
        if #unscoped > cap then
            emit(("  ... %d more"):format(#unscoped - cap), Color3.fromRGB(150, 158, 176))
        end
    end

    emit("")
    if anyDoor then
        emit("VERDICT: payouts are replicated client-side.", Color3.fromRGB(120, 230, 150))
        emit("Read the DOOR line that names a ticket, open that one.", Color3.fromRGB(200, 210, 225))
    else
        emit("VERDICT: no payout data in this screen.", Color3.fromRGB(255, 120, 120))
        emit("Either the roll lands on click (server-side, nothing to read", Color3.fromRGB(200, 210, 225))
        emit("ahead) or the container name missed the pattern list —", Color3.fromRGB(200, 210, 225))
        emit("press F3 while the doors are visible to force a full dump.", Color3.fromRGB(200, 210, 225))
    end

    if #stateLines > 0 then
        emit("")
        emit("replicated state", Color3.fromRGB(120, 190, 255))
        local cap = math.min(#stateLines, 30)
        for i = 1, cap do
            emit("  " .. stateLines[i], Color3.fromRGB(170, 178, 196))
        end
        if #stateLines > cap then
            emit(("  ... %d more"):format(#stateLines - cap), Color3.fromRGB(150, 158, 176))
        end
    end

    if #history > 0 then
        emit("")
        emit("your opens (door -> payout)", Color3.fromRGB(120, 190, 255))
        local cap = math.min(#history, 20)
        for i = #history - cap + 1, #history do
            local h = history[i]
            emit(("  door %d -> %s"):format(h.door or 0, h.payout),
                Color3.fromRGB(170, 178, 196))
        end
    end

    if #remoteLog > 0 then
        emit("")
        emit(("remote traffic (last %d of %d)"):format(
            math.min(#remoteLog, 12), remoteCount), Color3.fromRGB(120, 190, 255))
        for i = math.max(1, #remoteLog - 11), #remoteLog do
            local r = remoteLog[i]
            emit(("  %s %s :: %s"):format(r.dir, r.name, fmt(r.args)),
                dirColor(r.dir))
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
        local b = buckets[idx] or {}
        local score = 0
        for _, f in ipairs(b) do
            local v = f.value:lower()
            if v:find("ticket", 1, true) or v:find("билет", 1, true) then score += 100 end
            if v:find("golden", 1, true) then score += 50 end
        end
        if score > bestScore then best, bestScore = idx, score end
    end
    if not best then return end

    local labels = { "i", "ii", "iii" }
    for _, c in next, screen:GetDescendants() do
        if c:IsA("TextButton") or c:IsA("ImageButton") then
            local n = (c.Name or ""):lower():gsub("%s+", "")
            if n == labels[best] or n == tostring(best) then
                autoPickedFor = screen
                emit(("AUTO-PICK -> door %d (score %d)"):format(best, bestScore),
                    Color3.fromRGB(120, 230, 150))
                task.wait(CONFIG.AutoPickDelay)
                if has("firesignal") then
                    pcall(firesignal, c.MouseButton1Click)
                elseif has("getconnections") then
                    for _, conn in next, getconnections(c.MouseButton1Click) do
                        pcall(function() conn:Fire() end)
                    end
                end
                return
            end
        end
    end
end

-- ══════════════════════════════════════════════════════════════════════
-- MAIN LOOP
-- ══════════════════════════════════════════════════════════════════════

local lastSignature = nil
local lastRender    = 0
local lastState     = 0
local cachedState   = {}

local function refreshState(force)
    if not force and os.clock() - lastState < 2 then return cachedState end
    lastState  = os.clock()
    cachedState = scanState()
    return cachedState
end

local function runPassive()
    local screen = findDoorScreen()
    if not screen then
        lastSignature = nil
        status.Text = "watching… F3 dump"
        return
    end

    local sig = screen:GetFullName() .. "#" .. tostring(#screen:GetDescendants())
    if sig == lastSignature then return end
    if os.clock() - lastRender < 0.5 then return end

    lastSignature = sig
    lastRender    = os.clock()
    status.Text   = "door screen found"

    local findings, buckets, unscoped, hits = analyse(screen)
    render(screen, findings, buckets, unscoped, hits, refreshState(false), false)
    tryAutoPick(screen, buckets)
end

-- F3 forces a dump of whichever enabled ScreenGui is largest on screen.
local function forcedDump()
    local best, bestArea = nil, 0
    for _, d in next, PlayerGui:GetChildren() do
        if d:IsA("ScreenGui") and d.Enabled and visibleChain(d) then
            local area = 0
            for _, c in next, d:GetDescendants() do
                if c:IsA("GuiObject") and c.Visible then
                    local s = c.AbsoluteSize
                    local a = s.X * s.Y
                    if a > area then area = a end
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
    local findings, buckets, unscoped, hits = analyse(best)
    render(best, findings, buckets, unscoped, hits, refreshState(true), true)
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

task.spawn(function()
    while getgenv().ForsakenDetectorLoaded do
        local ok, err = pcall(runPassive)
        if not ok then warn("[FD] loop: " .. tostring(err)) end
        task.wait(CONFIG.PollInterval)
    end
end)

-- record which door produced what, for the history table
task.spawn(function()
    local seenCount = 0
    while getgenv().ForsakenDetectorLoaded do
        if #remoteLog > seenCount then
            for i = seenCount + 1, #remoteLog do
                local r = remoteLog[i]
                if r.dir == "IN" then
                    local s = fmt(r.args)
                    if (s:lower():find("candy", 1, true)
                    or s:lower():find("cane", 1, true)
                    or s:lower():find("ticket", 1, true))
                    and pendingPick then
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

getgenv().ForsakenDetectorUnload = function()
    getgenv().ForsakenDetectorLoaded = false
    if gui and gui.Parent then gui:Destroy() end
    print("[FD] unloaded")
end
