local Players   = game:GetService("Players")
local workspace = game:GetService("Workspace")

local player    = Players.LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
local hrp       = character:WaitForChild("HumanoidRootPart")
local humanoid  = character:WaitForChild("Humanoid")

local INITIAL_POS     = Vector3.new(124.663, -169.224, -573.175)
local STEP_HEIGHT     = 36
local STEP_INTERVAL   = 0.01
local GOAL_RANGE_SQ   = 200 * 200
local UI_UPDATE_EVERY = 5
local MAX_SECTIONS    = 10

local RAY_DIR     = Vector3.new(0, -(STEP_HEIGHT + 10), 0)
local RAY_OFFSETS = {
    Vector3.new(0,  0,  0),
    Vector3.new(2,  0,  0),
    Vector3.new(-2, 0,  0),
    Vector3.new(0,  0,  2),
    Vector3.new(0,  0, -2),
}

humanoid:SetStateEnabled(Enum.HumanoidStateType.Freefall,    false)
humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping,     false)
humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)

local running    = true
local stairCount = 0
local reachedTop = false

local rayParams = RaycastParams.new()
rayParams.FilterDescendantsInstances = {character}
rayParams.FilterType                 = Enum.RaycastFilterType.Exclude

local screenGui = Instance.new("ScreenGui")
screenGui.Name           = "StairClimberUI"
screenGui.ResetOnSpawn   = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.IgnoreGuiInset = true
screenGui.Parent         = player.PlayerGui

local frame = Instance.new("Frame")
frame.Size                   = UDim2.new(0, 210, 0, 110)
frame.Position               = UDim2.new(0.5, -105, 0, 16)
frame.BackgroundColor3       = Color3.fromRGB(12, 14, 20)
frame.BackgroundTransparency = 0.12
frame.BorderSizePixel        = 0
frame.ClipsDescendants       = true
frame.Parent                 = screenGui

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
layout.SortOrder           = Enum.SortOrder.LayoutOrder
layout.Parent              = frame

local function spacer(height, order)
    local pad = Instance.new("Frame")
    pad.Size                   = UDim2.new(1, 0, 0, height)
    pad.BackgroundTransparency = 1
    pad.LayoutOrder            = order
    pad.Parent                 = frame
end

spacer(8, 1)

local countLabel = Instance.new("TextLabel")
countLabel.Size                   = UDim2.new(1, 0, 0, 42)
countLabel.BackgroundTransparency = 1
countLabel.Text                   = "0 stairs"
countLabel.TextColor3             = Color3.fromRGB(215, 238, 255)
countLabel.Font                   = Enum.Font.GothamBold
countLabel.TextSize               = 28
countLabel.LayoutOrder            = 2
countLabel.Parent                 = frame

local statusLabel = Instance.new("TextLabel")
statusLabel.Size                   = UDim2.new(1, -16, 0, 16)
statusLabel.BackgroundTransparency = 1
statusLabel.Text                   = "Waiting..."
statusLabel.TextColor3             = Color3.fromRGB(130, 210, 130)
statusLabel.Font                   = Enum.Font.Gotham
statusLabel.TextSize               = 11
statusLabel.LayoutOrder            = 3
statusLabel.Parent                 = frame

spacer(6, 4)

local stopBtn = Instance.new("TextButton")
stopBtn.Size             = UDim2.new(1, -20, 0, 28)
stopBtn.BackgroundColor3 = Color3.fromRGB(195, 55, 55)
stopBtn.Text             = "⏹  STOP"
stopBtn.TextColor3       = Color3.fromRGB(255, 255, 255)
stopBtn.Font             = Enum.Font.GothamBold
stopBtn.TextSize         = 13
stopBtn.BorderSizePixel  = 0
stopBtn.LayoutOrder      = 5
stopBtn.Parent           = frame

local btnCorner = Instance.new("UICorner")
btnCorner.CornerRadius = UDim.new(0, 7)
btnCorner.Parent       = stopBtn

local function setStatus(msg, color)
    statusLabel.Text       = msg
    statusLabel.TextColor3 = color or Color3.fromRGB(130, 210, 130)
end

local goals = {}

local function addGoal(inst)
    if inst.Name:lower() == "goal" then
        goals[inst] = true
    end
end

for _, d in ipairs(workspace:GetDescendants()) do addGoal(d) end
local goalConn = workspace.DescendantAdded:Connect(addGoal)

local function getInstancePos(inst)
    if inst:IsA("BasePart") then return inst.Position end
    if inst:IsA("Model") and inst.PrimaryPart then return inst.PrimaryPart.Position end
    local part = inst:FindFirstChildWhichIsA("BasePart", true)
    return part and part.Position
end

local function findGoalNearby()
    for goal in pairs(goals) do
        if not goal.Parent then
            goals[goal] = nil
        else
            local pos = getInstancePos(goal)
            if pos then
                local d = pos - hrp.Position
                if d:Dot(d) <= GOAL_RANGE_SQ then return goal end
            end
        end
    end
    return nil
end

local function getStairs()
    local things = workspace:FindFirstChild("__THINGS")
    local ic     = things and things:FindFirstChild("__INSTANCE_CONTAINER")
    local active = ic     and ic:FindFirstChild("Active")
    local sth    = active and active:FindFirstChild("StairwayToHeaven")
    return sth and sth:FindFirstChild("Stairs")
end

local function getSectionY(section)
    if section:IsA("Model") then
        if not section:FindFirstChildWhichIsA("BasePart", true) then return nil end
        local cf = section:GetBoundingBox()
        return cf.Position.Y
    end
    local pos = getInstancePos(section)
    return pos and pos.Y
end

local function isStandingOn(section)
    for _, off in ipairs(RAY_OFFSETS) do
        local result = workspace:Raycast(hrp.Position + off, Vector3.new(0, -8, 0), rayParams)
        if result and (result.Instance == section or result.Instance:IsDescendantOf(section)) then
            return true
        end
    end
    return false
end

local function trimSections()
    local stairs = getStairs()
    if not stairs then return end

    local sections = stairs:GetChildren()
    if #sections <= MAX_SECTIONS then return end

    local list = {}
    for _, section in ipairs(sections) do
        local y = getSectionY(section)
        if y then table.insert(list, {section = section, y = y}) end
    end
    if #list == 0 then return end
    table.sort(list, function(a, b) return a.y < b.y end)

    if not reachedTop then
        if not isStandingOn(list[#list].section) then return end
        reachedTop = true
    end

    for i = 1, math.min(#sections - MAX_SECTIONS, #list) do
        list[i].section:Destroy()
    end
end

local function cleanup()
    goalConn:Disconnect()
    humanoid:SetStateEnabled(Enum.HumanoidStateType.Freefall,    true)
    humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping,     true)
    humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, true)
    if screenGui.Parent then screenGui:Destroy() end
end

local function markDone(msg)
    running = false
    countLabel.Text = stairCount .. " stairs"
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

local COS50 = math.cos(math.rad(50))

local function getLandingY(pos)
    local oy = pos.Y + STEP_HEIGHT + 8
    for _, off in ipairs(RAY_OFFSETS) do
        local origin = Vector3.new(pos.X + off.X, oy, pos.Z + off.Z)
        local result = workspace:Raycast(origin, RAY_DIR, rayParams)
        if result and result.Normal.Y >= COS50 then
            return result.Position.Y + 3
        end
    end
    return nil
end

local function getStairStartPos()
    local stairs = getStairs()
    if stairs then
        local kids = stairs:GetChildren()
        if #kids > 0 then
            local pos = getInstancePos(kids[math.random(1, #kids)])
            if pos then return pos + Vector3.new(0, 4, 0) end
        end
    end
    return INITIAL_POS
end

local function waitForEnterTeleport()
    local things    = workspace:FindFirstChild("__THINGS")
    local inst      = things and things:FindFirstChild("Instances")
    local sth       = inst   and inst:FindFirstChild("StairwayToHeaven")
    local tps       = sth    and sth:FindFirstChild("Teleports")
    local enterPart = tps    and tps:FindFirstChild("EnterTeleport")
    enterPart = enterPart or workspace:FindFirstChild("EnterTeleport", true)

    if not enterPart then
        setStatus("EnterTeleport not found, skipping.", Color3.fromRGB(255, 170, 60))
        task.wait(1)
        return true
    end

    setStatus("Walk into EnterTeleport...", Color3.fromRGB(210, 210, 80))
    local part = (enterPart:IsA("BasePart") and enterPart)
              or (enterPart:IsA("Model") and enterPart.PrimaryPart)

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

local function teleport(pos)
    hrp.Anchored = true
    hrp.CFrame   = CFrame.new(pos)
    hrp.Anchored = false
end

setStatus("Teleporting to start...", Color3.fromRGB(100, 170, 255))
task.wait(0.5)
teleport(INITIAL_POS)
task.wait(0.4)

waitForEnterTeleport()
if not running then return end

setStatus("Finding stair...", Color3.fromRGB(100, 255, 160))
task.wait(0.2)
teleport(getStairStartPos())
task.wait(0.4)

local waiting = false
setStatus("Climbing...", Color3.fromRGB(100, 220, 255))

while running do
    if findGoalNearby() then
        markDone("🎉 Goal reached!")
        break
    end

    local cur   = hrp.Position
    local landY = getLandingY(cur)

    if landY then
        if waiting then
            waiting = false
            setStatus("Climbing...", Color3.fromRGB(100, 220, 255))
        end
        teleport(Vector3.new(cur.X, landY, cur.Z))
        trimSections()
        stairCount += 1
        if stairCount % UI_UPDATE_EVERY == 0 then
            countLabel.Text = stairCount .. " stairs"
        end
    elseif not waiting then
        waiting = true
        setStatus("Waiting for next floor...", Color3.fromRGB(255, 195, 70))
    end

    task.wait(STEP_INTERVAL)
end
