-- Blox Fruits Bounty Farm v2 (cozy edition)
-- Players only. Skips safe-zone / protected players. Runs real combos, not random skill spam.
-- RightShift = farm on/off | RightControl = hide/show window

local Players      = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local RunService   = game:GetService("RunService")
local VIM          = game:GetService("VirtualInputManager")
local VirtualUser  = game:GetService("VirtualUser")
local HttpService  = game:GetService("HttpService")
local TeleportSvc  = game:GetService("TeleportService")
local UIS          = game:GetService("UserInputService")
local CoreGui      = game:GetService("CoreGui")

local lp = Players.LocalPlayer
local function getCam() return workspace.CurrentCamera end

-- replace any previous instance
if getgenv then
    local g = getgenv()
    if g.__BountyFarmCleanup then pcall(g.__BountyFarmCleanup) end
end

----------------------------------------------------------------------
-- Config
----------------------------------------------------------------------
local CFG = {
    Farm            = false,
    TargetMode      = "Nearest",   -- Nearest | Highest bounty | Lowest HP
    MinBounty       = 0,
    MinLevel        = 0,
    MaxLevel        = 2550,
    SkipAllies      = true,
    SkipSafeZone    = true,
    TargetTimeout   = 25,
    NoDamageTimeout = 6,
    TweenSpeed      = 280,
    BehindOffset    = 4,
    HeightOffset    = 1,
    SkillRange      = 70,
    ComboGap        = 0.12,
    HoldTime        = 0.15,
    ComboPause      = 0.35,
    CheckCooldown   = false,
    InputMode       = "VIM",       -- VIM | keypress (use keypress if VIM input is blocked)
    FleeHealthPct   = 35,
    ResumeHealthPct = 85,
    FleeHeight      = 400,
    HopWhenEmpty    = false,
    HopDelay        = 6,
    AutoPvP         = true,
    Aimbot          = false,
    AimHold         = true,
    AimPredict      = true,
    ShowFOV         = true,
    AimFOV          = 160,
    AimSmooth       = 0.25,
    AimPart         = "HumanoidRootPart",
    Speed           = false,
    SpeedValue      = 40,
    Jump            = false,
    JumpValue       = 90,
    InfJump         = false,
    ESP             = true,
    AntiAFK         = true,
}

local PRESETS = {
    { "Balanced",     "Melee X, Fruit Z, Sword Z, Fruit X, Fruit C, Melee C, Fruit V" },
    { "Fruit Burst",  "Fruit Z, Fruit X, Fruit C, Fruit V, Wait 0.2, Fruit F" },
    { "Sword Weave",  "Sword Z, Fruit Z, Sword X, Fruit X, Wait 0.2, Fruit C" },
    { "Melee Chain",  "Melee Z, Melee X, Melee C, Melee V, Fruit V" },
    { "Gun Poke",     "Gun M1, Gun Z, Fruit Z, Fruit X, Gun X" },
}

local VALID_CLASS = { Melee = true, Fruit = true, Sword = true, Gun = true, Any = true }
local VALID_KEY   = { Z = true, X = true, C = true, V = true, F = true, M1 = true }

----------------------------------------------------------------------
-- State / helpers
----------------------------------------------------------------------
local running = true
local conns = {}
local UI = {}
local target, targetAt = nil, 0
local blacklist = {}
local kills = 0
local activeTween
local comboSteps = {}
local lastHP, lastDmgAt = nil, 0
local startBounty

local function char()   return lp.Character end
local function hrp(c)   return c and c:FindFirstChild("HumanoidRootPart") end
local function hum(c)   return c and c:FindFirstChildOfClass("Humanoid") end
local function alive(c) local h = hum(c) return h ~= nil and h.Health > 0 end

local function setStatus(s) if UI.status then UI.status(s) end end
local function setTargetText(s) if UI.target then UI.target(s) end end

local function setFarm(v)
    CFG.Farm = v
    if not v then
        if activeTween then activeTween:Cancel() end
        target = nil
        setStatus("Idle")
        setTargetText("none")
    else
        setStatus("Starting")
    end
    if UI.repaintFarm then UI.repaintFarm() end
end

----------------------------------------------------------------------
-- Combo parsing
----------------------------------------------------------------------
local function parseCombo(text)
    local steps, bad = {}, 0
    for tok in string.gmatch(text, "[^,\n]+") do
        tok = tok:match("^%s*(.-)%s*$")
        if tok ~= "" then
            local w = tok:lower():match("^wait%s+([%d%.]+)$")
            if w and tonumber(w) then
                steps[#steps + 1] = { wait = tonumber(w) }
            else
                local cls, k, hold = tok:match("^(%a+)%s+(%w+):?([%d%.]*)$")
                if cls and k then
                    cls = cls:sub(1, 1):upper() .. cls:sub(2):lower()
                    k = k:upper()
                    if VALID_CLASS[cls] and VALID_KEY[k] then
                        steps[#steps + 1] = { cls = cls, key = k, hold = tonumber(hold) }
                    else
                        bad += 1
                    end
                else
                    bad += 1
                end
            end
        end
    end
    return steps, bad
end

local function applyCombo(text)
    local steps, bad = parseCombo(text)
    if #steps == 0 then
        if UI.comboInfo then UI.comboInfo("No valid steps, keeping the old combo.", true) end
        return
    end
    comboSteps = steps
    if UI.comboInfo then
        UI.comboInfo(("%d steps loaded%s"):format(#steps, bad > 0 and (", " .. bad .. " skipped") or ""), bad > 0)
    end
end

applyCombo(PRESETS[1][2])

----------------------------------------------------------------------
-- Player / zone checks
----------------------------------------------------------------------
local function levelOf(p)
    local d = p:FindFirstChild("Data")
    local l = d and d:FindFirstChild("Level")
    return l and tonumber(l.Value) or 0
end

local function bountyOf(p)
    local ls = p:FindFirstChild("leaderstats")
    local b = ls and (ls:FindFirstChild("Bounty/Honor") or ls:FindFirstChild("Bounty") or ls:FindFirstChild("Honor"))
    return b and tonumber(b.Value) or nil
end

-- FILL: SafeZones folder path is the usual Blox Fruits location; if a patch moves it,
-- the ForceField check and the no-damage drop still keep you off protected players.
local safeParts, safeAt = {}, 0
local SAFE_MARGIN = 4
local function refreshSafeParts()
    if os.clock() - safeAt < 3 then return end
    safeAt = os.clock()
    safeParts = {}
    local wo = workspace:FindFirstChild("_WorldOrigin")
    local sz = wo and wo:FindFirstChild("SafeZones")
    if sz then
        for _, part in ipairs(sz:GetChildren()) do
            -- oversized parts would mark whole islands as safe, so ignore them
            if part:IsA("BasePart") and part.Size.X < 800 and part.Size.Z < 800 then
                safeParts[#safeParts + 1] = part
            end
        end
    end
end

local function inSafeZone(r)
    if not CFG.SkipSafeZone then return false end
    refreshSafeParts()
    for _, part in ipairs(safeParts) do
        local rel = part.CFrame:PointToObjectSpace(r.Position)
        local h = part.Size / 2 + Vector3.new(SAFE_MARGIN, SAFE_MARGIN, SAFE_MARGIN)
        if math.abs(rel.X) <= h.X and math.abs(rel.Y) <= h.Y and math.abs(rel.Z) <= h.Z then
            return true
        end
    end
    return false
end

local function valid(p)
    if not p or p == lp then return false, "self" end
    if blacklist[p] and blacklist[p] > os.clock() then return false, "dropped" end
    local c = p.Character
    if not (c and alive(c)) then return false, "dead" end
    local r = hrp(c)
    if not r then return false, "dead" end
    if c:FindFirstChildOfClass("ForceField") then return false, "protected" end
    if inSafeZone(r) then return false, "safe zone" end
    local lvl = levelOf(p)
    if lvl < CFG.MinLevel or lvl > CFG.MaxLevel then return false, "level" end
    if CFG.MinBounty > 0 then
        local b = bountyOf(p)
        if b and b < CFG.MinBounty then return false, "low bounty" end
    end
    if CFG.SkipAllies and p.Team and p.Team == lp.Team and p.Team.Name == "Marines" then return false, "ally" end
    return true
end

local lastWhy = ""
local function pickTarget()
    local me = hrp(char())
    if not me then return end
    local best, bestScore
    local why, seen = {}, 0
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= lp then
            seen += 1
            local ok, reason = valid(p)
            if ok then
                local r = hrp(p.Character)
                local dist = (r.Position - me.Position).Magnitude
                local score
                if CFG.TargetMode == "Highest bounty" then
                    score = -(bountyOf(p) or 0) + dist / 1e6
                elseif CFG.TargetMode == "Lowest HP" then
                    score = hum(p.Character).Health + dist / 1e4
                else
                    score = dist
                end
                if not bestScore or score < bestScore then best, bestScore = p, score end
            else
                why[reason] = (why[reason] or 0) + 1
            end
        end
    end
    local parts = {}
    for k, n in pairs(why) do parts[#parts + 1] = n .. " " .. k end
    lastWhy = (seen == 0) and "no other players in server" or (seen .. " players: " .. table.concat(parts, ", "))
    return best
end

----------------------------------------------------------------------
-- Movement
----------------------------------------------------------------------
table.insert(conns, RunService.Stepped:Connect(function()
    local c = char()
    if not (CFG.Farm and c) then return end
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

----------------------------------------------------------------------
-- Input + combo execution
----------------------------------------------------------------------
local VK = { Z = 0x5A, X = 0x58, C = 0x43, V = 0x56, F = 0x46 }

local function pressKey(k, hold)
    if CFG.InputMode == "keypress" and keypress and keyrelease and VK[k.Name] then
        keypress(VK[k.Name])
        task.wait(hold or CFG.HoldTime)
        keyrelease(VK[k.Name])
    else
        VIM:SendKeyEvent(true, k, false, game)
        task.wait(hold or CFG.HoldTime)
        VIM:SendKeyEvent(false, k, false, game)
    end
end

local function aimAt(part)
    if CFG.InputMode ~= "VIM" then return end -- the camera is already locked on the target
    local pos = part.Position
    if CFG.AimPredict then pos = pos + part.AssemblyLinearVelocity * 0.08 end
    local v, on = getCam():WorldToViewportPoint(pos)
    if on then VIM:SendMouseMoveEvent(v.X, v.Y, game) end
end

local function click()
    if CFG.InputMode == "keypress" and mouse1click then
        mouse1click()
        return
    end
    local s = getCam().ViewportSize
    VIM:SendMouseButtonEvent(s.X / 2, s.Y / 2, 0, true, game, 0)
    task.wait(0.05)
    VIM:SendMouseButtonEvent(s.X / 2, s.Y / 2, 0, false, game, 0)
end

local function classOf(t)
    local tip = string.lower(t.ToolTip or "")
    if tip:find("melee") then return "Melee" end
    if tip:find("fruit") then return "Fruit" end
    if tip:find("sword") then return "Sword" end
    if tip:find("gun") then return "Gun" end
    return "Other"
end

local function equippedTool()
    local c = char()
    if c then
        for _, t in ipairs(c:GetChildren()) do
            if t:IsA("Tool") then return t end
        end
    end
end

local function findTool(cls)
    if cls == "Any" then
        local e = equippedTool()
        if e then return e end
        local bp = lp:FindFirstChild("Backpack")
        if bp then
            for _, t in ipairs(bp:GetChildren()) do
                if t:IsA("Tool") then return t end
            end
        end
        return nil
    end
    local c, bp = char(), lp:FindFirstChild("Backpack")
    if c then
        for _, t in ipairs(c:GetChildren()) do
            if t:IsA("Tool") and classOf(t) == cls then return t end
        end
    end
    if bp then
        for _, t in ipairs(bp:GetChildren()) do
            if t:IsA("Tool") and classOf(t) == cls then return t end
        end
    end
end

local function equip(t)
    local h = hum(char())
    if h and t.Parent ~= char() then
        h:EquipTool(t)
        task.wait(0.08)
    end
end

-- FILL: cooldown UI path is best-effort; unknown layouts count as ready.
local function skillReady(tool, k)
    if not CFG.CheckCooldown or k == "M1" then return true end
    local ok, res = pcall(function()
        local pg = lp:FindFirstChild("PlayerGui")
        local main = pg and pg:FindFirstChild("Main")
        local skills = main and main:FindFirstChild("Skills")
        local frame = skills and skills:FindFirstChild(tool.Name)
        local slot = frame and frame:FindFirstChild(k)
        local cd = slot and slot:FindFirstChild("Cooldown")
        if cd and cd:IsA("GuiObject") then return cd.Size.X.Scale <= 0.02 end
        return true
    end)
    return (not ok) or res ~= false
end

local comboNote = "ready"

local function runCombo()
    local pressed, far, cooling = 0, false, false
    local missing = {}
    for _, st in ipairs(comboSteps) do
        if not (CFG.Farm and valid(target) and alive(char())) then break end
        if st.wait then
            task.wait(st.wait)
        else
            local tool = findTool(st.cls)
            local tr = hrp(target.Character)
            local me = hrp(char())
            if not tool then
                missing[st.cls] = true
            elseif tr and me then
                local dist = (tr.Position - me.Position).Magnitude
                if dist > CFG.SkillRange then
                    far = true
                elseif not skillReady(tool, st.key) then
                    cooling = true
                else
                    equip(tool)
                    aimAt(tr)
                    if st.key == "M1" then
                        click()
                    else
                        pressKey(Enum.KeyCode[st.key], st.hold)
                    end
                    pressed += 1
                    task.wait(CFG.ComboGap)
                end
            end
        end
    end
    local parts = { pressed .. " keys sent" }
    if far then parts[#parts + 1] = "too far" end
    if cooling then parts[#parts + 1] = "cooldown" end
    local names = {}
    for k in pairs(missing) do names[#names + 1] = k end
    table.sort(names)
    if #names > 0 then parts[#parts + 1] = "no " .. table.concat(names, "/") .. " tool" end
    comboNote = table.concat(parts, ", ")
    task.wait(CFG.ComboPause)
end

----------------------------------------------------------------------
-- Survival / hop
----------------------------------------------------------------------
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
    while running and CFG.Farm and alive(char()) and hpPct() < CFG.ResumeHealthPct do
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
    local ok2, data = pcall(function() return HttpService:JSONDecode(body) end)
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

----------------------------------------------------------------------
-- GUI (cozy)
----------------------------------------------------------------------
local FONT, FONT_B = Enum.Font.Nunito, Enum.Font.GothamBold
local C = {
    bg     = Color3.fromRGB(34, 28, 38),
    side   = Color3.fromRGB(42, 35, 47),
    card   = Color3.fromRGB(54, 46, 60),
    text   = Color3.fromRGB(246, 236, 228),
    dim    = Color3.fromRGB(176, 162, 176),
    accent = Color3.fromRGB(255, 176, 140),
    lav    = Color3.fromRGB(190, 160, 255),
    off    = Color3.fromRGB(96, 84, 102),
    bad    = Color3.fromRGB(240, 128, 128),
    good   = Color3.fromRGB(150, 214, 160),
}

local function make(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end
local function corner(o, r) return make("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o) end

local gui = make("ScreenGui", {
    Name = HttpService:GenerateGUID(false):sub(1, 12),
    ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    IgnoreGuiInset = true,
})
pcall(function() if syn and syn.protect_gui then syn.protect_gui(gui) end end)
local okParent = pcall(function() gui.Parent = (gethui and gethui()) or CoreGui end)
if not okParent or not gui.Parent then gui.Parent = lp:WaitForChild("PlayerGui") end

-- aimbot FOV ring
local fov = make("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(320, 320), BackgroundTransparency = 1, Visible = false,
}, gui)
make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, fov)
make("UIStroke", { Color = C.lav, Thickness = 1.5, Transparency = 0.35 }, fov)

local main = make("Frame", {
    Size = UDim2.fromOffset(540, 380), Position = UDim2.new(0.5, -270, 0.5, -190),
    BackgroundColor3 = C.bg, BorderSizePixel = 0, ClipsDescendants = true,
}, gui)
corner(main, 16)
make("UIStroke", { Color = C.accent, Thickness = 1.5, Transparency = 0.6 }, main)

-- title bar
local bar = make("Frame", { Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = C.side, BorderSizePixel = 0 }, main)
make("TextLabel", {
    Size = UDim2.new(1, -110, 1, 0), Position = UDim2.fromOffset(16, 0), BackgroundTransparency = 1,
    Text = "bounty farm", TextXAlignment = Enum.TextXAlignment.Left, Font = FONT_B, TextSize = 16, TextColor3 = C.text,
}, bar)
make("TextLabel", {
    Size = UDim2.fromOffset(120, 40), Position = UDim2.new(0, 128, 0, 0), BackgroundTransparency = 1,
    Text = "v2  cozy edition", TextXAlignment = Enum.TextXAlignment.Left, Font = FONT, TextSize = 12, TextColor3 = C.dim,
}, bar)

local function barBtn(txt, xOff, col)
    local b = make("TextButton", {
        Size = UDim2.fromOffset(24, 24), Position = UDim2.new(1, xOff, 0.5, -12), BackgroundColor3 = col,
        Text = txt, Font = FONT_B, TextSize = 13, TextColor3 = C.bg, BorderSizePixel = 0, AutoButtonColor = true,
    }, bar)
    corner(b, 12)
    return b
end
local minBtn   = barBtn("-", -64, C.accent)
local closeBtn = barBtn("x", -34, C.bad)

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

-- sidebar + content
local side = make("Frame", { Size = UDim2.new(0, 118, 1, -40), Position = UDim2.fromOffset(0, 40), BackgroundColor3 = C.side, BorderSizePixel = 0 }, main)
make("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }, side)
make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, side)
local content = make("Frame", { Size = UDim2.new(1, -118, 1, -40), Position = UDim2.fromOffset(118, 40), BackgroundTransparency = 1 }, main)

local order = 0
local function nextOrder() order += 1 return order end

local pages, tabBtns = {}, {}
local function selectTab(name)
    for n, p in pairs(pages) do p.Visible = (n == name) end
    for n, b in pairs(tabBtns) do
        b.BackgroundColor3 = (n == name) and C.accent or C.side
        b.TextColor3 = (n == name) and C.bg or C.dim
    end
end

local function newTab(name)
    local b = make("TextButton", {
        Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = C.side, Text = name, Font = FONT_B, TextSize = 13,
        TextColor3 = C.dim, BorderSizePixel = 0, AutoButtonColor = false, LayoutOrder = nextOrder(),
    }, side)
    corner(b, 10)
    local page = make("ScrollingFrame", {
        Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3,
        ScrollBarImageColor3 = C.accent, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
    }, content)
    make("UIPadding", { PaddingTop = UDim.new(0, 10), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 12), PaddingBottom = UDim.new(0, 10) }, page)
    make("UIListLayout", { Padding = UDim.new(0, 7), SortOrder = Enum.SortOrder.LayoutOrder }, page)
    pages[name], tabBtns[name] = page, b
    table.insert(conns, b.MouseButton1Click:Connect(function() selectTab(name) end))
    return page
end

-- components
local repaint = {}

local function section(page, txt)
    make("TextLabel", {
        Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, Text = txt:upper(),
        TextXAlignment = Enum.TextXAlignment.Left, Font = FONT_B, TextSize = 11, TextColor3 = C.lav, LayoutOrder = nextOrder(),
    }, page)
end

local function card(page, h)
    local f = make("Frame", { Size = UDim2.new(1, 0, 0, h), BackgroundColor3 = C.card, BorderSizePixel = 0, LayoutOrder = nextOrder() }, page)
    corner(f, 12)
    return f
end

local function cardLabel(parent, txt, w)
    return make("TextLabel", {
        Size = UDim2.new(1, w or -70, 0, 20), Position = UDim2.fromOffset(12, 0), BackgroundTransparency = 1, Text = txt,
        TextXAlignment = Enum.TextXAlignment.Left, Font = FONT, TextSize = 14, TextColor3 = C.text,
    }, parent)
end

local function toggle(page, label, key, onChange)
    local f = card(page, 36)
    local l = cardLabel(f, label)
    l.Size = UDim2.new(1, -70, 1, 0)
    local sw = make("TextButton", {
        Size = UDim2.fromOffset(42, 22), Position = UDim2.new(1, -54, 0.5, -11), Text = "", AutoButtonColor = false, BorderSizePixel = 0,
    }, f)
    corner(sw, 11)
    local knob = make("Frame", { Size = UDim2.fromOffset(16, 16), BackgroundColor3 = C.text, BorderSizePixel = 0 }, sw)
    corner(knob, 8)
    local function paint(anim)
        local on = CFG[key]
        local pos = on and UDim2.new(1, -19, 0.5, -8) or UDim2.new(0, 3, 0.5, -8)
        sw.BackgroundColor3 = on and C.accent or C.off
        if anim then
            TweenService:Create(knob, TweenInfo.new(0.14), { Position = pos }):Play()
        else
            knob.Position = pos
        end
    end
    paint(false)
    repaint[key] = function() paint(true) end
    table.insert(conns, sw.MouseButton1Click:Connect(function()
        CFG[key] = not CFG[key]
        paint(true)
        if onChange then onChange(CFG[key]) end
    end))
end

local function slider(page, label, key, lo, hi, step, fmt)
    local f = card(page, 48)
    cardLabel(f, label, -90).Position = UDim2.fromOffset(12, 5)
    local val = make("TextLabel", {
        Size = UDim2.fromOffset(78, 20), Position = UDim2.new(1, -90, 0, 5), BackgroundTransparency = 1,
        TextXAlignment = Enum.TextXAlignment.Right, Font = FONT_B, TextSize = 13, TextColor3 = C.accent,
    }, f)
    local track = make("Frame", { Size = UDim2.new(1, -24, 0, 6), Position = UDim2.new(0, 12, 0, 34), BackgroundColor3 = C.off, BorderSizePixel = 0 }, f)
    corner(track, 3)
    local fill = make("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = C.accent, BorderSizePixel = 0 }, track)
    corner(fill, 3)
    local knob = make("Frame", {
        Size = UDim2.fromOffset(14, 14), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 0, 0.5, 0),
        BackgroundColor3 = C.text, BorderSizePixel = 0,
    }, track)
    corner(knob, 7)
    local function paint()
        local a = (CFG[key] - lo) / (hi - lo)
        fill.Size = UDim2.new(a, 0, 1, 0)
        knob.Position = UDim2.new(a, 0, 0.5, 0)
        val.Text = fmt and fmt(CFG[key]) or tostring(CFG[key])
    end
    local function setFromX(x)
        local a = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
        local v = lo + a * (hi - lo)
        v = math.floor(v / step + 0.5) * step
        CFG[key] = tonumber(string.format("%.3f", math.clamp(v, lo, hi)))
        paint()
    end
    paint()
    local hit = make("TextButton", { Size = UDim2.new(1, 0, 0, 26), Position = UDim2.fromOffset(0, 22), BackgroundTransparency = 1, Text = "" }, f)
    local dragging = false
    table.insert(conns, hit.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            setFromX(i.Position.X)
        end
    end))
    table.insert(conns, UIS.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            setFromX(i.Position.X)
        end
    end))
    table.insert(conns, UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))
end

local function cycle(page, label, key, options)
    local f = card(page, 36)
    local l = cardLabel(f, label)
    l.Size = UDim2.new(1, -150, 1, 0)
    local b = make("TextButton", {
        Size = UDim2.fromOffset(128, 24), Position = UDim2.new(1, -140, 0.5, -12), BackgroundColor3 = C.off,
        Text = tostring(CFG[key]), Font = FONT_B, TextSize = 12, TextColor3 = C.text, BorderSizePixel = 0,
    }, f)
    corner(b, 8)
    table.insert(conns, b.MouseButton1Click:Connect(function()
        local idx = table.find(options, CFG[key]) or 0
        CFG[key] = options[(idx % #options) + 1]
        b.Text = tostring(CFG[key])
    end))
end

local function fmtK(v)
    if v >= 1000000 then return string.format("%.1fM", v / 1e6) end
    if v >= 1000 then return string.format("%dk", math.floor(v / 1000)) end
    return tostring(v)
end

-- tabs
local pFarm   = newTab("Farm")
local pCombo  = newTab("Combo")
local pAim    = newTab("Aim")
local pPlayer = newTab("Player")
local pMore   = newTab("More")

-- Farm page
do
    local startBtn = make("TextButton", {
        Size = UDim2.new(1, 0, 0, 42), BackgroundColor3 = C.good, Text = "start farm", Font = FONT_B, TextSize = 16,
        TextColor3 = C.bg, BorderSizePixel = 0, LayoutOrder = nextOrder(),
    }, pFarm)
    corner(startBtn, 14)
    UI.repaintFarm = function()
        startBtn.Text = CFG.Farm and "stop farm" or "start farm"
        startBtn.BackgroundColor3 = CFG.Farm and C.bad or C.good
    end
    table.insert(conns, startBtn.MouseButton1Click:Connect(function() setFarm(not CFG.Farm) end))

    local st = card(pFarm, 78)
    local function line(y, col)
        return make("TextLabel", {
            Size = UDim2.new(1, -24, 0, 18), Position = UDim2.fromOffset(12, y), BackgroundTransparency = 1, Text = "",
            TextXAlignment = Enum.TextXAlignment.Left, Font = FONT, TextSize = 13, TextColor3 = col, TextTruncate = Enum.TextTruncate.AtEnd,
        }, st)
    end
    local l1, l2, l3, l4 = line(6, C.text), line(24, C.dim), line(42, C.dim), line(60, C.dim)
    l1.Text, l2.Text, l3.Text, l4.Text = "status: idle", "target: none", "kills: 0", "bounty: n/a"
    UI.status = function(s) l1.Text = "status: " .. s:lower() end
    UI.target = function(s) l2.Text = "target: " .. s end
    UI.kills  = function(n) l3.Text = "kills: " .. n end
    UI.bounty = function(s) l4.Text = "bounty: " .. s end

    section(pFarm, "targeting (players only)")
    cycle(pFarm, "Pick target by", "TargetMode", { "Nearest", "Highest bounty", "Lowest HP" })
    slider(pFarm, "Min target bounty", "MinBounty", 0, 30000000, 50000, fmtK)
    slider(pFarm, "Min level", "MinLevel", 0, 2550, 10)
    slider(pFarm, "Max level", "MaxLevel", 0, 2550, 10)
    toggle(pFarm, "Skip Marine allies", "SkipAllies")
    toggle(pFarm, "Skip safe-zone players", "SkipSafeZone")

    section(pFarm, "movement")
    slider(pFarm, "Tween speed", "TweenSpeed", 80, 500, 10)
    slider(pFarm, "Behind target", "BehindOffset", 0, 15, 1)
    slider(pFarm, "Height offset", "HeightOffset", -3, 15, 1)
end

-- Combo page
do
    section(pCombo, "presets")
    local grid = make("Frame", { Size = UDim2.new(1, 0, 0, 72), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, pCombo)
    make("UIGridLayout", { CellSize = UDim2.new(1 / 3, -6, 0, 32), CellPadding = UDim2.fromOffset(6, 6), SortOrder = Enum.SortOrder.LayoutOrder }, grid)

    section(pCombo, "combo (edit freely)")
    local box = make("TextBox", {
        Size = UDim2.new(1, 0, 0, 78), BackgroundColor3 = C.card, Text = PRESETS[1][2], MultiLine = true, TextWrapped = true,
        ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        Font = FONT, TextSize = 14, TextColor3 = C.text, PlaceholderText = "Fruit Z, Sword Z, Fruit X ...",
        BorderSizePixel = 0, LayoutOrder = nextOrder(),
    }, pCombo)
    corner(box, 12)
    make("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }, box)

    for i, p in ipairs(PRESETS) do
        local b = make("TextButton", {
            BackgroundColor3 = C.card, Text = p[1], Font = FONT_B, TextSize = 12, TextColor3 = C.text, BorderSizePixel = 0, LayoutOrder = i,
        }, grid)
        corner(b, 10)
        table.insert(conns, b.MouseButton1Click:Connect(function()
            box.Text = p[2]
            applyCombo(p[2])
        end))
    end
    table.insert(conns, box.FocusLost:Connect(function() applyCombo(box.Text) end))

    local info = make("TextLabel", {
        Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, Font = FONT, TextSize = 12, TextColor3 = C.dim, LayoutOrder = nextOrder(),
        Text = "Step = Class Key, optional hold like Fruit Z:0.6. Wait 0.3 adds a pause.\nClasses: Melee Fruit Sword Gun Any. Keys: Z X C V F M1.",
    }, pCombo)
    UI.comboInfo = function(s, warn)
        info.Text = s
        info.TextColor3 = warn and C.bad or C.good
    end

    section(pCombo, "timing")
    slider(pCombo, "Skill range", "SkillRange", 10, 200, 5)
    slider(pCombo, "Gap between steps", "ComboGap", 0.02, 1, 0.02)
    slider(pCombo, "Default key hold", "HoldTime", 0.02, 1.5, 0.01)
    slider(pCombo, "Pause after combo", "ComboPause", 0.05, 2, 0.05)
    cycle(pCombo, "Input method", "InputMode", { "VIM", "keypress" })
    toggle(pCombo, "Skip skills on cooldown (beta)", "CheckCooldown")
end

-- Aim page
do
    section(pAim, "aimbot")
    toggle(pAim, "Aimbot", "Aimbot")
    toggle(pAim, "Only while holding right mouse", "AimHold")
    toggle(pAim, "Predict movement", "AimPredict")
    toggle(pAim, "Show FOV circle", "ShowFOV")
    slider(pAim, "FOV radius", "AimFOV", 40, 500, 5)
    slider(pAim, "Smoothing (higher = snappier)", "AimSmooth", 0.05, 1, 0.05)
    cycle(pAim, "Aim at", "AimPart", { "HumanoidRootPart", "Head" })
end

-- Player page
do
    section(pPlayer, "movement")
    toggle(pPlayer, "Speed boost", "Speed")
    slider(pPlayer, "Speed (studs/s)", "SpeedValue", 20, 120, 2)
    toggle(pPlayer, "Jump boost", "Jump")
    slider(pPlayer, "Jump power", "JumpValue", 50, 250, 5)
    toggle(pPlayer, "Infinite jump", "InfJump")

    section(pPlayer, "extras")
    toggle(pPlayer, "Target ESP highlight", "ESP")
    toggle(pPlayer, "Anti-AFK", "AntiAFK")
end

-- More page
do
    section(pMore, "pvp")
    toggle(pMore, "Auto-enable PvP", "AutoPvP")

    section(pMore, "survival")
    slider(pMore, "Flee below HP %", "FleeHealthPct", 5, 90, 5)
    slider(pMore, "Resume at HP %", "ResumeHealthPct", 20, 100, 5)
    slider(pMore, "Flee height", "FleeHeight", 50, 1500, 50)

    section(pMore, "target safety")
    slider(pMore, "Drop target after (s)", "TargetTimeout", 5, 120, 5)
    slider(pMore, "Drop if no damage (s)", "NoDamageTimeout", 2, 30, 1)

    section(pMore, "server")
    toggle(pMore, "Hop when no targets", "HopWhenEmpty")
    slider(pMore, "Hop delay (s)", "HopDelay", 2, 120, 2)

    make("TextLabel", {
        Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, TextWrapped = true, Font = FONT, TextSize = 12, TextColor3 = C.dim,
        Text = "RightShift: farm on/off    RightControl: hide window", LayoutOrder = nextOrder(),
    }, pMore)
end

selectTab("Farm")
UI.repaintFarm()

-- minimize
local minimized = false
table.insert(conns, minBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    side.Visible, content.Visible = not minimized, not minimized
    main.Size = minimized and UDim2.fromOffset(540, 40) or UDim2.fromOffset(540, 380)
    minBtn.Text = minimized and "+" or "-"
end))

----------------------------------------------------------------------
-- Auto PvP
----------------------------------------------------------------------
-- FILL: Blox Fruits toggles PvP through the CommF_ remote. If a patch renames it, edit here.
local function enablePvp()
    pcall(function()
        local rem = game:GetService("ReplicatedStorage"):WaitForChild("Remotes", 3)
        local comm = rem and rem:WaitForChild("CommF_", 3)
        if comm then comm:InvokeServer("EnablePvp") end
    end)
end

task.spawn(function()
    local last = 0
    while running do
        task.wait(1)
        if CFG.AutoPvP and CFG.Farm and os.clock() - last > 20 then
            last = os.clock()
            enablePvp()
        end
    end
end)

----------------------------------------------------------------------
-- Aimbot, player mods, ESP, bounty readout
----------------------------------------------------------------------
table.insert(conns, RunService.RenderStepped:Connect(function()
    fov.Visible = CFG.Aimbot and CFG.ShowFOV and not CFG.Farm
    fov.Size = UDim2.fromOffset(CFG.AimFOV * 2, CFG.AimFOV * 2)
    if not CFG.Aimbot or CFG.Farm then return end
    if CFG.AimHold and not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then return end

    local c = getCam()
    local vp = c.ViewportSize
    local center = Vector2.new(vp.X / 2, vp.Y / 2)
    local bestPos, bestD
    for _, p in ipairs(Players:GetPlayers()) do
        if valid(p) then
            local part = p.Character:FindFirstChild(CFG.AimPart) or hrp(p.Character)
            if part then
                local pos = part.Position
                if CFG.AimPredict then pos = pos + part.AssemblyLinearVelocity * 0.08 end
                local v, on = c:WorldToViewportPoint(pos)
                if on then
                    local d = (Vector2.new(v.X, v.Y) - center).Magnitude
                    if d <= CFG.AimFOV and (not bestD or d < bestD) then bestPos, bestD = pos, d end
                end
            end
        end
    end
    if bestPos then
        c.CFrame = c.CFrame:Lerp(CFrame.new(c.CFrame.Position, bestPos), CFG.AimSmooth)
    end
end))

-- Speed: the game keeps resetting WalkSpeed, so push the character the extra distance ourselves.
table.insert(conns, RunService.Heartbeat:Connect(function(dt)
    local c = char()
    local h, r = hum(c), hrp(c)
    if not (h and r) then return end
    if CFG.Speed and not CFG.Farm and h.MoveDirection.Magnitude > 0 then
        local extra = math.max(CFG.SpeedValue - h.WalkSpeed, 0)
        r.CFrame = r.CFrame + h.MoveDirection * extra * math.min(dt, 0.1)
    end
end))

-- Jump boost: set the launch velocity right after the game starts the jump.
table.insert(conns, UIS.JumpRequest:Connect(function()
    local c = char()
    local h, r = hum(c), hrp(c)
    if not (h and r) then return end
    if CFG.InfJump then h:ChangeState(Enum.HumanoidStateType.Jumping) end
    if CFG.Jump and h.FloorMaterial ~= Enum.Material.Air then
        task.delay(0.03, function()
            local rr = hrp(char())
            if rr then
                local v = rr.AssemblyLinearVelocity
                rr.AssemblyLinearVelocity = Vector3.new(v.X, CFG.JumpValue, v.Z)
            end
        end)
    end
end))

table.insert(conns, lp.Idled:Connect(function()
    if CFG.AntiAFK then
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end
end))

local function clearESP()
    for _, p in ipairs(Players:GetPlayers()) do
        local c = p.Character
        local hl = c and c:FindFirstChild("_bf_hl")
        if hl then hl:Destroy() end
    end
end

task.spawn(function()
    while running do
        task.wait(0.6)
        if CFG.ESP then
            local n = 0
            for _, p in ipairs(Players:GetPlayers()) do
                local c = p.Character
                local hl = c and c:FindFirstChild("_bf_hl")
                if p ~= lp and c and valid(p) and n < 24 then
                    n += 1
                    if not hl then
                        hl = Instance.new("Highlight")
                        hl.Name = "_bf_hl"
                        hl.FillTransparency = 0.75
                        hl.FillColor = C.lav
                        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                        hl.Parent = c
                    end
                    hl.OutlineColor = (p == target) and C.bad or C.accent
                elseif hl then
                    hl:Destroy()
                end
            end
        else
            clearESP()
        end
    end
end)

task.spawn(function()
    while running do
        task.wait(2)
        local cur
        local ls = lp:FindFirstChild("leaderstats")
        local b = ls and (ls:FindFirstChild("Bounty/Honor") or ls:FindFirstChild("Bounty") or ls:FindFirstChild("Honor"))
        cur = b and tonumber(b.Value) or nil
        if cur then
            startBounty = startBounty or cur
            local gain = cur - startBounty
            UI.bounty(("%s  (%s%s this session)"):format(fmtK(cur), gain >= 0 and "+" or "-", fmtK(math.abs(gain))))
        else
            UI.bounty("n/a")
        end
    end
end)

----------------------------------------------------------------------
-- Main farm loop
----------------------------------------------------------------------
local emptySince
task.spawn(function()
    while running do
        task.wait()
        if not CFG.Farm then task.wait(0.2) continue end

        local c = char()
        if not (c and alive(c) and hrp(c)) then setStatus("Waiting for respawn") task.wait(1) continue end

        if hpPct() < CFG.FleeHealthPct then healUp() continue end

        -- kill counter
        if target and target.Character and hum(target.Character) and hum(target.Character).Health <= 0 then
            kills += 1
            UI.kills(kills)
            target = nil
        end

        -- drop targets that became invalid (safe zone, protection, left, etc.) or timed out
        local timedOut = target and (os.clock() - targetAt) > CFG.TargetTimeout
        if not valid(target) or timedOut then
            if timedOut then blacklist[target] = os.clock() + 60 end
            target = pickTarget()
            targetAt = os.clock()
            local th = target and hum(target.Character)
            lastHP, lastDmgAt = th and th.Health or nil, os.clock()
        end

        if not target then
            setTargetText("none")
            setStatus("Searching - " .. lastWhy)
            emptySince = emptySince or os.clock()
            if CFG.HopWhenEmpty and os.clock() - emptySince > CFG.HopDelay then
                hop()
                emptySince = os.clock() + 10
            end
            continue
        end
        emptySince = nil

        local tr, me = hrp(target.Character), hrp(c)
        if not (tr and me) then continue end
        local dist = (tr.Position - me.Position).Magnitude

        -- no-damage fallback: protected targets never lose health.
        -- the clock only runs while we are close enough to actually hit them.
        local th = hum(target.Character)
        if th then
            if dist > CFG.SkillRange or lastHP == nil or th.Health < lastHP then lastDmgAt = os.clock() end
            lastHP = th.Health
            if os.clock() - lastDmgAt > CFG.NoDamageTimeout then
                blacklist[target] = os.clock() + 90
                target = nil
                lastHP = nil
                continue
            end
        end

        setTargetText(("%s  (Lv %d)"):format(target.Name, math.floor(levelOf(target))))
        if dist > CFG.SkillRange then
            setStatus(("Flying - %d studs away"):format(math.floor(dist)))
        else
            setStatus("Fighting - " .. comboNote)
        end
        local behind = tr.CFrame * CFrame.new(0, CFG.HeightOffset, CFG.BehindOffset)
        tweenTo(CFrame.new(behind.Position, tr.Position))
        local cam = getCam()
        cam.CFrame = CFrame.new(cam.CFrame.Position, tr.Position)
        runCombo()
    end
end)

----------------------------------------------------------------------
-- Hotkeys + cleanup
----------------------------------------------------------------------
table.insert(conns, UIS.InputBegan:Connect(function(i, gp)
    if gp then return end
    if i.KeyCode == Enum.KeyCode.RightShift then
        setFarm(not CFG.Farm)
    elseif i.KeyCode == Enum.KeyCode.RightControl then
        main.Visible = not main.Visible
    end
end))

local function cleanup()
    running = false
    CFG.Farm = false
    if activeTween then activeTween:Cancel() end
    for _, cn in ipairs(conns) do pcall(function() cn:Disconnect() end) end
    pcall(clearESP)
    pcall(function() gui:Destroy() end)
end

table.insert(conns, closeBtn.MouseButton1Click:Connect(cleanup))
if getgenv then getgenv().__BountyFarmCleanup = cleanup end
