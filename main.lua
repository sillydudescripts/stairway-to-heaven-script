-- Services (cached at top — avoids repeated global lookups)
local Players      = game:GetService("Players")
local RunService   = game:GetService("RunService")
local workspace    = game:GetService("Workspace")

local player    = Players.LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
local hrp       = character:WaitForChild("HumanoidRootPart")
local humanoid  = character:WaitForChild("Humanoid")

-- Constants
local INITIAL_POS      = Vector3.new(124.663, -169.224, -573.175)
local STEP_HEIGHT      = 36
local STEP_INTERVAL    = 0.01
local GOAL_RANGE_SQ    = 200 * 200  -- squared avoids sqrt every check
local GOAL_SCAN_EVERY  = 30         -- full workspace scan interval (steps)
local UI_UPDATE_EVERY  = 5          -- only redraw stair counter every N steps

-- Pre-baked raycast offsets (no table creation per frame)
local RAY_DIR     = Vector3.new(0, -(STEP_HEIGHT + 10), 0)
local RAY_OFFSETS = {
    Vector3.new(0,  0,  0),
    Vector3.new(2,  0,  0),
    Vector3.new(-2, 0,  0),
    Vector3.new(0,  0,  2),
    Vector3.new(0,  0, -2),
}

-- Roblox performance tweaks
workspace.StreamingEnabled = false  -- disable if enabled; prevents chunk unloads mid-climb
humanoid:SetStateEnabled(Enum.HumanoidStateType.Freefall,   false)
humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping,    false)
humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)

-- State
local running      = true
local stairCount   = 0
local stepsSince   = 0  -- shared counter for both goal scan and UI update

-- ── UI ──────────────────────────────────────────────────────────────────────
local screenGui = Instance.new("ScreenGui")
screenGui.Name           = "StairClimberUI"
screenGui.ResetOnSpawn   = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.IgnoreGuiInset = true
screenGui.Parent         = player.PlayerGui

local frame = Instance.new("Frame")
frame.Size                  = UDim2.new(0, 210, 0, 110)
frame.Position              = UDim2.new(0.5, -105, 0, 16)
frame.BackgroundColor3      = Color3.fromRGB(12, 14, 20)
frame.BackgroundTransparency = 0.12
frame.BorderSizePixel       = 0
frame.ClipsDescendants      = true
frame.Parent                = screenGui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 12)
corner.Parent       = frame

local stroke = Instance.new("UIStroke")
stroke.Color     = Color3.fromRGB(90, 170, 255)
stroke.Thickness = 1.5
stroke.Parent    = frame

local layout = Instance.new("UIListLayout")
layout.FillDirection       = Enum.FillDirection.Vertical
layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
layout.VerticalAlignment   = Enum.VerticalAlignment.Top
layout.Padding             = UDim.new(0, 0)
layout.Parent              = frame

local topPad = Instance.new("Frame")
topPad.Size                  = UDim2.new(1, 0, 0, 8)
topPad.BackgroundTransparency = 1
topPad.Parent                = frame

local countLabel = Instance.new("TextLabel")
countLabel.Size               = UDim2.new(1, 0, 0, 42)
countLabel.BackgroundTransparency = 1
countLabel.Text               = "0 stairs"
countLabel.TextColor3         = Color3.fromRGB(215, 238, 255)
countLabel.Font               = Enum.Font.GothamBold
countLabel.TextSize           = 28
countLabel.Parent             = frame

local statusLabel = Instance.new("TextLabel")
statusLabel.Size               = UDim2.new(1, -16, 0, 16)
statusLabel.BackgroundTransparency = 1
statusLabel.Text               = "Waiting..."
statusLabel.TextColor3         = Color3.fromRGB(130, 210, 130)
statusLabel.Font               = Enum.Font.Gotham
statusLabel.TextSize           = 11
statusLabel.TextXAlignment     = Enum.TextXAlignment.Center
statusLabel.Parent             = frame

local gap = Instance.new("Frame")
gap.Size                  = UDim2.new(1, 0, 0, 6)
gap.BackgroundTransparency = 1
gap.Parent                = frame

local stopBtn = Instance.new("TextButton")
stopBtn.Size            = UDim2.new(1, -20, 0, 28)
stopBtn.BackgroundColor3 = Color3.fromRGB(195, 55, 55)
stopBtn.Text            = "⏹  STOP"
stopBtn.TextColor3      = Color3.fromRGB(255, 255, 255)
stopBtn.Font            = Enum.Font.GothamBold
stopBtn.TextSize        = 13
stopBtn.BorderSizePixel = 0
stopBtn.Parent          = frame

local btnCorner = Instance.new("UICorner")
btnCorner.CornerRadius = UDim.new(0, 7)
btnCorner.Parent       = stopBtn

-- ── UI helpers ───────────────────────────────────────────────────────────────
local function setStatus(msg, color)
    statusLabel.Text       = msg
    statusLabel.TextColor3 = color or Color3.fromRGB(130, 210, 130)
end

local lastCountStr = "0 stairs"
local function updateCount()
    -- Build string only when it actually changed (avoids GC churn)
    local s = stairCount .. " stairs"
    if s ~= lastCountStr then
        lastCountStr     = s
        countLabel.Text  = s
    end
end

local function cleanup()
    humanoid:SetStateEnabled(Enum.HumanoidStateType.Freefall,    true)
    humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping,     true)
    humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, true)
    if screenGui and screenGui.Parent then screenGui:Destroy() end
end

local function markDone(msg)
    running = false
    setStatus(msg or "Done.", Color3.fromRGB(100, 255, 160))
    stopBtn.BackgroundColor3 = Color3.fromRGB(40, 130, 75)
    stopBtn.Text = "✓ Done"
    task.delay(1.5, cleanup)
end

stopBtn.MouseButton1Click:Connect(function()
    if not running then return end
    running = false
    cleanup()
end)

-- ── Raycasting ───────────────────────────────────────────────────────────────
local rayParams = RaycastParams.new()
rayParams.FilterDescendantsInstances = {character}
rayParams.FilterType                 = Enum.RaycastFilterType.Exclude

-- cos(50°) precomputed — avoids math.deg + math.acos per hit
local COS50 = math.cos(math.rad(50))

local function getLandingY(pos)
    -- Reuse a single origin vector to reduce allocations
    local ox = pos.X
    local oy = pos.Y + STEP_HEIGHT + 8
    local oz = pos.Z
    for i = 1, #RAY_OFFSETS do
        local off    = RAY_OFFSETS[i]
        local origin = Vector3.new(ox + off.X, oy, oz + off.Z)
        local result = workspace:Raycast(origin, RAY_DIR, rayParams)
        if result and result.Normal.Y >= COS50 then
            return result.Position.Y + 3
        end
    end
    return nil
end

-- ── Goal search ──────────────────────────────────────────────────────────────
local cachedGoal     = nil
local goalScanTimer  = GOAL_SCAN_EVERY  -- force scan on first call

local function getInstancePos(inst)
    if inst:IsA("BasePart") then return inst.Position end
    if inst.PrimaryPart     then return inst.PrimaryPart.Position end
    for _, d in ipairs(inst:GetDescendants()) do
        if d:IsA("BasePart") then return d.Position end
    end
    return nil
end

local function findGoalNearby()
    goalScanTimer += 1

    -- Fast path: validate cached goal without workspace scan
    if cachedGoal and goalScanTimer < GOAL_SCAN_EVERY then
        local pos = getInstancePos(cachedGoal)
        if pos then
            local dx = pos.X - hrp.Position.X
            local dy = pos.Y - hrp.Position.Y
            local dz = pos.Z - hrp.Position.Z
            if (dx*dx + dy*dy + dz*dz) <= GOAL_RANGE_SQ then
                return cachedGoal
            end
        end
        cachedGoal = nil
        return nil
    end

    -- Full scan
    goalScanTimer = 0
    local px, py, pz = hrp.Position.X, hrp.Position.Y, hrp.Position.Z

    local function search(parent)
        for _, child in ipairs(parent:GetChildren()) do
            if child.Name:lower() == "goal" then
                local pos = getInstancePos(child)
                if pos then
                    local dx = pos.X - px
                    local dy = pos.Y - py
                    local dz = pos.Z - pz
                    if (dx*dx + dy*dy + dz*dz) <= GOAL_RANGE_SQ then
                        return child
                    end
                end
            end
            local found = search(child)
            if found then return found end
        end
    end

    cachedGoal = search(workspace)
    return cachedGoal
end

-- ── Stair start lookup ───────────────────────────────────────────────────────
local function getStairStartPos()
    local things = workspace:FindFirstChild("__THINGS")
    if things then
        local ic     = things:FindFirstChild("__INSTANCE_CONTAINER")
        local active = ic     and ic:FindFirstChild("Active")
        local sth    = active and active:FindFirstChild("StairwayToHeaven")
        local stairs = sth    and sth:FindFirstChild("Stairs")
        if stairs then
            local kids = stairs:GetChildren()
            if #kids > 0 then
                local picked = kids[math.random(1, #kids)]
                if picked:IsA("Model") then
                    local pp = picked.PrimaryPart
                    if pp then return pp.Position + Vector3.new(0, 4, 0) end
                    for _, d in ipairs(picked:GetDescendants()) do
                        if d:IsA("BasePart") then return d.Position + Vector3.new(0, 4, 0) end
                    end
                elseif picked:IsA("BasePart") then
                    return picked.Position + Vector3.new(0, 4, 0)
                end
            end
        end
    end
    return INITIAL_POS
end

-- ── EnterTeleport wait ───────────────────────────────────────────────────────
local function waitForEnterTeleport()
    local enterPart
    local things = workspace:FindFirstChild("__THINGS")
    if things then
        local inst = things:FindFirstChild("Instances")
        local sth  = inst and inst:FindFirstChild("StairwayToHeaven")
        local tps  = sth  and sth:FindFirstChild("Teleports")
        enterPart  = tps  and tps:FindFirstChild("EnterTeleport")
    end
    if not enterPart then
        enterPart = workspace:FindFirstChild("EnterTeleport", true)
    end
    if not enterPart then
        setStatus("EnterTeleport not found, skipping.", Color3.fromRGB(255, 170, 60))
        task.wait(1)
        return true
    end

    setStatus("Walk into EnterTeleport...", Color3.fromRGB(210, 210, 80))
    local part = (enterPart:IsA("BasePart") and enterPart)
              or (enterPart:IsA("Model")    and enterPart.PrimaryPart)

    if part then
        local hs = part.Size / 2
        while running do
            local diff = hrp.Position - part.Position
            if math.abs(diff.X) <= hs.X + 3
            and math.abs(diff.Y) <= hs.Y + 4
            and math.abs(diff.Z) <= hs.Z + 3 then
                return true
            end
            task.wait(0.05)
        end
    else
        local hit  = false
        local conn = enterPart.Touched:Connect(function(p)
            if p:IsDescendantOf(character) then hit = true end
        end)
        while running and not hit do task.wait(0.05) end
        conn:Disconnect()
        return hit
    end
    return false
end

-- ── Main ─────────────────────────────────────────────────────────────────────
setStatus("Teleporting to start...", Color3.fromRGB(100, 170, 255))
task.wait(0.5)
hrp.Anchored = true
hrp.CFrame   = CFrame.new(INITIAL_POS)
hrp.Anchored = false
task.wait(0.4)

waitForEnterTeleport()
if not running then return end

setStatus("Finding stair...", Color3.fromRGB(100, 255, 160))
task.wait(0.2)
hrp.Anchored = true
hrp.CFrame   = CFrame.new(getStairStartPos())
hrp.Anchored = false
task.wait(0.4)

setStatus("Climbing...", Color3.fromRGB(100, 220, 255))

while running do
    stepsSince += 1

    if findGoalNearby() then
        markDone("🎉 Goal reached!")
        break
    end

    local landY = getLandingY(hrp.Position)

    if not landY then
        setStatus("Waiting for next floor...", Color3.fromRGB(255, 195, 70))
        repeat
            task.wait(STEP_INTERVAL)
            if not running then break end
            landY = getLandingY(hrp.Position)
            if findGoalNearby() then markDone("🎉 Goal reached!") break end
        until landY or not running
        if not running then break end
        setStatus("Climbing...", Color3.fromRGB(100, 220, 255))
    end

    if landY then
        local cur = hrp.Position
        hrp.Anchored = true
        hrp.CFrame   = CFrame.new(cur.X, landY, cur.Z)
        hrp.Anchored = false
        stairCount  += 1

        -- Only update the label every N steps instead of every step
        if stepsSince % UI_UPDATE_EVERY == 0 then
            updateCount()
        end
    end

    task.wait(STEP_INTERVAL)
end
