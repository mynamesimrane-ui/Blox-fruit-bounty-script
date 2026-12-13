-- Blox Fruits Bounty Farm + GUI
-- Fruit-agnostic: cycles every hotbar tool and presses Z/X/C/V/F via virtual input.
-- RightShift = farm on/off | RightControl = hide/show GUI

local Players      = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local RunService   = game:GetService("RunService")
local VIM          = game:GetService("VirtualInputManager")
local HttpService  = game:GetService("HttpService")
local TeleportSvc  = game:GetService("TeleportService")
local UIS          = game:GetService("UserInputService")
local CoreGui      = game:GetService("CoreGui")

local lp  = Players.LocalPlayer
local cam = workspace.CurrentCamera

-- kill any previous instance
if getgenv then
    local g = getgenv()
    if g.__BountyFarmCleanup then pcall(g.__BountyFarmCleanup) end
end

----------------------------------------------------------------------
-- Config / state
----------------------------------------------------------------------
local CFG = {
    Enabled         = false,
    TweenSpeed      = 280,
    BehindOffset    = 4,
    HeightOffset    = 1,
    SkillGap        = 0.12,
    HoldTime        = 0.15,
    FleeHealthPct   = 35,    -- percent
    ResumeHealthPct = 85,    -- percent
    FleeHeight      = 400,
    TargetTimeout   = 25,
    MinLevel        = 0,
    MaxLevel        = 2550,
    SkipAllies      = true,
    HopWhenEmpty    = true,
    HopDelay        = 6,
    UseClick        = true,
}

local SkillOrder = { "Z", "X", "C", "V", "F" }
local SkillOn    = { Z = true, X = true, C = true, V = true, F = true }

local alive_flag = true      -- false = script torn down
local target, targetAt = nil, 0
local blacklist = {}
local kills = 0
local conns = {}
local activeTween
local statusText = "Idle"

local function char()  return lp.Character end
local function hrp(c)  return c and c:FindFirstChild("HumanoidRootPart") end
local function hum(c)  return c and c:FindFirstChildOfClass("Humanoid") end
local function alive(c) local h = hum(c) return h ~= nil and h.Health > 0 end

----------------------------------------------------------------------
-- GUI
----------------------------------------------------------------------
local C = {
    bg     = Color3.fromRGB(16, 16, 22),
    panel  = Color3.fromRGB(26, 26, 36),
    item   = Color3.fromRGB(36, 36, 50),
    text   = Color3.fromRGB(230, 230, 240),
    dim    = Color3.fromRGB(150, 150, 170),
    accent = Color3.fromRGB(110, 90, 255),
    on     = Color3.fromRGB(60, 190, 110),
    off    = Color3.fromRGB(200, 70, 80),
}

local function make(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end

local function corner(o, r) return make("UICorner", { CornerRadius = UDim.new(0, r or 6) }, o) end

local gui = make("ScreenGui", {
    Name = HttpService:GenerateGUID(false):sub(1, 12),
    ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    IgnoreGuiInset = true,
})
pcall(function() if syn and syn.protect_gui then syn.protect_gui(gui) end end)
local okParent = pcall(function() gui.Parent = (gethui and gethui()) or CoreGui end)
if not okParent or not gui.Parent then gui.Parent = lp:WaitForChild("PlayerGui") end

local main = make("Frame", {
    Size = UDim2.fromOffset(320, 470),
    Position = UDim2.fromOffset(60, 120),
    BackgroundColor3 = C.bg,
    BorderSizePixel = 0,
}, gui)
corner(main, 10)
make("UIStroke", { Color = C.accent, Thickness = 1.2, Transparency = 0.35 }, main)

-- title bar
local bar = make("Frame", { Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = C.panel, BorderSizePixel = 0 }, main)
corner(bar, 10)
make("Frame", { Size = UDim2.new(1, 0, 0, 10), Position = UDim2.new(0, 0, 1, -10), BackgroundColor3 = C.panel, BorderSizePixel = 0 }, bar)
make("TextLabel", {
    Size = UDim2.new(1, -80, 1, 0), Position = UDim2.fromOffset(12, 0),
    BackgroundTransparency = 1, Text = "Bounty Farm", TextXAlignment = Enum.TextXAlignment.Left,
    Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = C.text,
}, bar)

local function barBtn(txt, xOff)
    local b = make("TextButton", {
        Size = UDim2.fromOffset(26, 24), Position = UDim2.new(1, xOff, 0.5, -12),
        BackgroundColor3 = C.item, Text = txt, Font = Enum.Font.GothamBold,
        TextSize = 14, TextColor3 = C.text, AutoButtonColor = true, BorderSizePixel = 0,
    }, bar)
    corner(b, 6)
    return b
end
local minBtn   = barBtn("-", -64)
local closeBtn = barBtn("x", -34)

-- drag
do
    local dragging, dragStart, startPos
    table.insert(conns, bar.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, i.Position, main.Position
        end
    end))
    table.insert(conns, UIS.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - dragStart
            main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
    table.insert(conns, UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))
end

-- body
local body = make("ScrollingFrame", {
    Size = UDim2.new(1, 0, 1, -36), Position = UDim2.fromOffset(0, 36),
    BackgroundTransparency = 1, BorderSizePixel = 0,
    ScrollBarThickness = 3, ScrollBarImageColor3 = C.accent,
    CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, main)
make("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 12), PaddingBottom = UDim.new(0, 10) }, body)
make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, body)

local order = 0
local function nextOrder() order += 1 return order end

local function header(txt)
    make("TextLabel", {
        Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, Text = txt:upper(),
        TextXAlignment = Enum.TextXAlignment.Left, Font = Enum.Font.GothamBold,
        TextSize = 11, TextColor3 = C.dim, LayoutOrder = nextOrder(),
    }, body)
end

-- start / stop
local startBtn = make("TextButton", {
    Size = UDim2.new(1, 0, 0, 38), BackgroundColor3 = C.on, Text = "START FARM",
    Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = Color3.new(1, 1, 1),
    BorderSizePixel = 0, LayoutOrder = nextOrder(),
}, body)
corner(startBtn, 8)

-- status
local statusBox = make("Frame", { Size = UDim2.new(1, 0, 0, 62), BackgroundColor3 = C.panel, BorderSizePixel = 0, LayoutOrder = nextOrder() }, body)
corner(statusBox, 8)
local statusLbl = make("TextLabel", {
    Size = UDim2.new(1, -16, 0, 20), Position = UDim2.fromOffset(8, 6), BackgroundTransparency = 1,
    Text = "Status: Idle", TextXAlignment = Enum.TextXAlignment.Left,
    Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = C.text, TextTruncate = Enum.TextTruncate.AtEnd,
}, statusBox)
local targetLbl = make("TextLabel", {
    Size = UDim2.new(1, -16, 0, 18), Position = UDim2.fromOffset(8, 26), BackgroundTransparency = 1,
    Text = "Target: none", TextXAlignment = Enum.TextXAlignment.Left,
    Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.dim, TextTruncate = Enum.TextTruncate.AtEnd,
}, statusBox)
local killsLbl = make("TextLabel", {
    Size = UDim2.new(1, -16, 0, 16), Position = UDim2.fromOffset(8, 44), BackgroundTransparency = 1,
    Text = "Kills: 0", TextXAlignment = Enum.TextXAlignment.Left,
    Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.dim,
}, statusBox)

local function setStatus(s) statusText = s statusLbl.Text = "Status: " .. s end

local function refreshStart()
    if CFG.Enabled then
        startBtn.Text, startBtn.BackgroundColor3 = "STOP FARM", C.off
    else
        startBtn.Text, startBtn.BackgroundColor3 = "START FARM", C.on
    end
end

local function setEnabled(v)
    CFG.Enabled = v
    if not v then
        if activeTween then activeTween:Cancel() end
        target = nil
        targetLbl.Text = "Target: none"
        setStatus("Idle")
    else
        setStatus("Starting")
    end
    refreshStart()
end

table.insert(conns, startBtn.MouseButton1Click:Connect(function() setEnabled(not CFG.Enabled) end))

-- toggle row
local function toggleRow(label, key)
    local row = make("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.item, BorderSizePixel = 0, LayoutOrder = nextOrder() }, body)
    corner(row, 6)
    make("TextLabel", {
        Size = UDim2.new(1, -70, 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1,
        Text = label, TextXAlignment = Enum.TextXAlignment.Left, Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.text,
    }, row)
    local b = make("TextButton", {
        Size = UDim2.fromOffset(48, 20), Position = UDim2.new(1, -56, 0.5, -10),
        Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
    }, row)
    corner(b, 5)
    local function paint()
        b.Text = CFG[key] and "ON" or "OFF"
        b.BackgroundColor3 = CFG[key] and C.on or C.off
    end
    paint()
    table.insert(conns, b.MouseButton1Click:Connect(function() CFG[key] = not CFG[key] paint() end))
end

-- number row
local function numRow(label, key, lo, hi)
    local row = make("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.item, BorderSizePixel = 0, LayoutOrder = nextOrder() }, body)
    corner(row, 6)
    make("TextLabel", {
        Size = UDim2.new(1, -90, 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1,
        Text = label, TextXAlignment = Enum.TextXAlignment.Left, Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.text,
    }, row)
    local box = make("TextBox", {
        Size = UDim2.fromOffset(68, 20), Position = UDim2.new(1, -76, 0.5, -10),
        BackgroundColor3 = C.bg, Text = tostring(CFG[key]), ClearTextOnFocus = false,
        Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = C.text, BorderSizePixel = 0,
    }, row)
    corner(box, 5)
    table.insert(conns, box.FocusLost:Connect(function()
        local n = tonumber(box.Text)
        if n then CFG[key] = math.clamp(n, lo, hi) end
        box.Text = tostring(CFG[key])
    end))
end

header("Movement")
numRow("Tween speed (studs/s)", "TweenSpeed", 50, 600)
numRow("Behind offset", "BehindOffset", 0, 20)
numRow("Height offset", "HeightOffset", -5, 20)

header("Targeting")
numRow("Min level", "MinLevel", 0, 2550)
numRow("Max level", "MaxLevel", 0, 2550)
numRow("Target timeout (s)", "TargetTimeout", 5, 120)
toggleRow("Skip Marine allies", "SkipAllies")

header("Combat")
numRow("Skill gap (s)", "SkillGap", 0.02, 2)
numRow("Key hold (s)", "HoldTime", 0.02, 3)
toggleRow("M1 click after skills", "UseClick")

-- skill toggles
do
    header("Skills")
    local row = make("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, body)
    make("UIGridLayout", { CellSize = UDim2.new(0.2, -4, 1, 0), CellPadding = UDim2.fromOffset(5, 0), SortOrder = Enum.SortOrder.LayoutOrder }, row)
    for i, k in ipairs(SkillOrder) do
        local b = make("TextButton", {
            Text = k, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = Color3.new(1, 1, 1),
            BorderSizePixel = 0, LayoutOrder = i,
        }, row)
        corner(b, 6)
        local function paint() b.BackgroundColor3 = SkillOn[k] and C.accent or C.item b.TextColor3 = SkillOn[k] and Color3.new(1, 1, 1) or C.dim end
        paint()
        table.insert(conns, b.MouseButton1Click:Connect(function() SkillOn[k] = not SkillOn[k] paint() end))
    end
end

header("Survival")
numRow("Flee below HP %", "FleeHealthPct", 5, 90)
numRow("Resume at HP %", "ResumeHealthPct", 20, 100)
numRow("Flee height", "FleeHeight", 50, 2000)

header("Server")
toggleRow("Hop when no targets", "HopWhenEmpty")
numRow("Hop delay (s)", "HopDelay", 2, 120)

make("TextLabel", {
    Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, LayoutOrder = nextOrder(),
    Text = "RightShift: farm on/off   RightControl: hide GUI", TextWrapped = true,
    Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = C.dim,
}, body)

-- minimize
local minimized = false
table.insert(conns, minBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    body.Visible = not minimized
    main.Size = minimized and UDim2.fromOffset(320, 36) or UDim2.fromOffset(320, 470)
    minBtn.Text = minimized and "+" or "-"
end))

----------------------------------------------------------------------
-- Farm logic
----------------------------------------------------------------------
-- noclip while farming
table.insert(conns, RunService.Stepped:Connect(function()
    local c = char()
    if not (CFG.Enabled and c) then return end
    for _, p in ipairs(c:GetDescendants()) do
        if p:IsA("BasePart") then p.CanCollide = false end
    end
end))

local function tweenTo(cf)
    local r = hrp(char())
    if not r then return end
    local dist = (r.Position - cf.Position).Magnitude
    if dist < 6 then r.CFrame = cf return end
    if activeTween then activeTween:Cancel() end
    activeTween = TweenService:Create(r, TweenInfo.new(dist / CFG.TweenSpeed, Enum.EasingStyle.Linear), { CFrame = cf })
    activeTween:Play()
end

local function levelOf(p)
    local d = p:FindFirstChild("Data")
    local l = d and d:FindFirstChild("Level")
    return l and l.Value or 0
end

local function valid(p)
    if not p or p == lp then return false end
    if blacklist[p] and blacklist[p] > os.clock() then return false end
    local c = p.Character
    if not (c and alive(c) and hrp(c)) then return false end
    if c:FindFirstChildOfClass("ForceField") then return false end
    local lvl = levelOf(p)
    if lvl < CFG.MinLevel or lvl > CFG.MaxLevel then return false end
    if CFG.SkipAllies and p.Team and p.Team == lp.Team and p.Team.Name == "Marines" then return false end
    return true
end

local function pickTarget()
    local me = hrp(char())
    if not me then return end
    local best, bestD
    for _, p in ipairs(Players:GetPlayers()) do
        if valid(p) then
            local d = (hrp(p.Character).Position - me.Position).Magnitude
            if not bestD or d < bestD then best, bestD = p, d end
        end
    end
    return best
end

local function key(k, hold)
    VIM:SendKeyEvent(true, k, false, game)
    task.wait(hold or CFG.HoldTime)
    VIM:SendKeyEvent(false, k, false, game)
end

local function aimAt(part)
    local v, on = cam:WorldToViewportPoint(part.Position)
    if on then VIM:SendMouseMoveEvent(v.X, v.Y, game) end
end

local function click()
    local s = cam.ViewportSize
    VIM:SendMouseButtonEvent(s.X / 2, s.Y / 2, 0, true, game, 0)
    task.wait(0.05)
    VIM:SendMouseButtonEvent(s.X / 2, s.Y / 2, 0, false, game, 0)
end

local function toolList()
    local out, c, bp = {}, char(), lp:FindFirstChild("Backpack")
    if c then for _, t in ipairs(c:GetChildren()) do if t:IsA("Tool") then out[#out + 1] = t end end end
    if bp then for _, t in ipairs(bp:GetChildren()) do if t:IsA("Tool") then out[#out + 1] = t end end end
    return out
end

local function equip(t)
    local h = hum(char())
    if h and t.Parent ~= char() then h:EquipTool(t) task.wait(0.08) end
end

local function attackCycle(tPart)
    for _, t in ipairs(toolList()) do
        if not (CFG.Enabled and valid(target)) then return end
        equip(t)
        for _, name in ipairs(SkillOrder) do
            if not (CFG.Enabled and valid(target)) then return end
            if SkillOn[name] then
                aimAt(tPart)
                key(Enum.KeyCode[name])
                task.wait(CFG.SkillGap)
            end
        end
        if CFG.UseClick then aimAt(tPart) click() end
    end
end

local function hpPct()
    local h = hum(char())
    return h and (h.Health / h.MaxHealth) * 100 or 100
end

local function healUp()
    local r = hrp(char())
    if not r then return end
    setStatus("Healing")
    local up = CFrame.new(r.Position.X, r.Position.Y + CFG.FleeHeight, r.Position.Z)
    tweenTo(up)
    while alive_flag and CFG.Enabled and alive(char()) and hpPct() < CFG.ResumeHealthPct do
        local rr = hrp(char())
        if rr then rr.CFrame = CFrame.new(rr.Position.X, up.Y, rr.Position.Z) end
        task.wait(0.5)
    end
end

local function hop()
    setStatus("Hopping server")
    local ok, body = pcall(function()
        return game:HttpGet(("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Desc&limit=100"):format(game.PlaceId))
    end)
    if not ok then setStatus("Hop failed (HttpGet)") return end
    local ok2, data = pcall(HttpService.JSONDecode, HttpService, body)
    if not ok2 then return end
    local pool = {}
    for _, s in ipairs(data.data or {}) do
        if s.id ~= game.JobId and s.playing < s.maxPlayers - 1 and s.playing >= 8 then
            pool[#pool + 1] = s.id
        end
    end
    if #pool > 0 then
        TeleportSvc:TeleportToPlaceInstance(game.PlaceId, pool[math.random(#pool)], lp)
    end
end

local emptySince
task.spawn(function()
    while alive_flag do
        task.wait()
        if not CFG.Enabled then task.wait(0.2) continue end

        local c = char()
        if not (c and alive(c) and hrp(c)) then setStatus("Waiting for respawn") task.wait(1) continue end

        if hpPct() < CFG.FleeHealthPct then healUp() continue end

        -- count a kill when the current target died
        if target and target.Character and hum(target.Character) and hum(target.Character).Health <= 0 then
            kills += 1
            killsLbl.Text = "Kills: " .. kills
            target = nil
        end

        if not valid(target) or (os.clock() - targetAt) > CFG.TargetTimeout then
            if target and (os.clock() - targetAt) > CFG.TargetTimeout then
                blacklist[target] = os.clock() + 60
            end
            target = pickTarget()
            targetAt = os.clock()
        end

        if not target then
            targetLbl.Text = "Target: none"
            setStatus("Searching")
            emptySince = emptySince or os.clock()
            if CFG.HopWhenEmpty and os.clock() - emptySince > CFG.HopDelay then
                hop()
                emptySince = os.clock() + 10
            end
            continue
        end
        emptySince = nil

        local tr = hrp(target.Character)
        if tr then
            targetLbl.Text = ("Target: %s  (Lv %d)"):format(target.Name, levelOf(target))
            setStatus("Attacking")
            local behind = tr.CFrame * CFrame.new(0, CFG.HeightOffset, CFG.BehindOffset)
            tweenTo(CFrame.new(behind.Position, tr.Position))
            cam.CFrame = CFrame.new(cam.CFrame.Position, tr.Position)
            attackCycle(tr)
        end
    end
end)

----------------------------------------------------------------------
-- Hotkeys + cleanup
----------------------------------------------------------------------
table.insert(conns, UIS.InputBegan:Connect(function(i, gp)
    if gp then return end
    if i.KeyCode == Enum.KeyCode.RightShift then
        setEnabled(not CFG.Enabled)
    elseif i.KeyCode == Enum.KeyCode.RightControl then
        main.Visible = not main.Visible
    end
end))

local function cleanup()
    alive_flag = false
    CFG.Enabled = false
    if activeTween then activeTween:Cancel() end
    for _, cn in ipairs(conns) do pcall(function() cn:Disconnect() end) end
    pcall(function() gui:Destroy() end)
end

table.insert(conns, closeBtn.MouseButton1Click:Connect(cleanup))
if getgenv then getgenv().__BountyFarmCleanup = cleanup end

refreshStart()
