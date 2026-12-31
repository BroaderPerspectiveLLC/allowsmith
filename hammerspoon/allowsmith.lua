-- ============================================================================
-- Allowsmith (Muse Auto Approver) for Hammerspoon
-- Automatically clicks HITL approval prompts ("Allow for this task",
-- "Allow once", "Allow") in Meta Muse via macOS Accessibility (AXPress)
-- without moving your mouse cursor.
-- ============================================================================

local CONFIG = {
    -- Priority order for approval buttons (first match wins)
    buttonPriority = {
        "Allow all once",
        "Allow for this task",
        "Allow once",
        "Allow",
        "Reply",
    },

    -- Only Meta Muse (bundle) — not Cursor "Muse Accept" helpers
    targetBundleIDs = {
        "com.meta.endo",
    },
    targetAppNames = {
        "Muse",
        "Meta Muse",
    },
    matchSubstrings = false,

    -- Browser Muse windows are identified by muse.ai, not by window title.
    browserBundleIDs = {
        "com.microsoft.edgemac",
        "com.google.Chrome",
        "com.apple.Safari",
        "org.mozilla.firefox",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
        "company.thebrowser.dia",
    },
    museWebHosts = {
        "muse.ai",
    },

    -- Polling & debounce
    pollIntervalSeconds = 0.35,
    cooldownSeconds     = 0.8,
    maxTraversalDepth   = 28,
    maxNodesPerWindow   = 2500,
    -- Browser pages nest the prompt deeper than the Mac app.
    browserMaxTraversalDepth = 28,
    browserMaxNodesPerWindow = 2500,

    -- Guardrails scan the local prompt text only, not chat history.
    -- If ANY pattern appears and Guardrails is on, Allowsmith pauses.
    blocklist = {
        "Delete",
        "Purchase",
        "Send",
        "Remove",
        "Format",
        "Erase",
        "Checkout",
        "Pay now",
        "Confirm purchase",
        "Place order",
        "Wire transfer",
        "Payment",
        "Credit card",
        "Permanently",
        "Empty Trash",
        "Factory reset",
        "Password",
        "Terminal",
        "rm -rf",
        "sudo",
        "mkfs",
        "chmod 777",
        ".ssh",
        ".env",
        "Keychain",
    },

    -- Circuit breaker. Trips only while Guardrails is on.
    rateLimitWindowSeconds = 10,
    -- High enough for several visible Muse browser windows to approve together.
    rateLimitMaxClicks = 8,
    repeatWindowSeconds = 30,
    repeatLimit = 3,

    -- Optional allowlist: if non-empty, AT LEAST ONE keyword must appear in the
    -- dialog/window text for auto-click to proceed. Leave {} to allow all non-blocked.
    allowlist = {},

    -- Global toggle hotkey: Cmd + Alt + Shift + M
    hotkeyMods = { "cmd", "alt", "shift" },
    hotkeyKey  = "M",

    -- Start active on Hammerspoon launch/reload
    enabledOnStart = true,

    -- Show a brief alert when a button is auto-clicked
    notifyOnClickDefault = true,

    -- Category defaults (both on = current behavior)
    computerUseDefault = true,
    otherApprovalsDefault = true,
    -- Guardrails default on. Turn off for fully autonomous approvals.
    guardrailsDefault = true,
    -- Browser Muse approvals stay off until the user turns the toggle on.
    browserApprovalsDefault = false,
    -- Reply prompts stay off until the user turns the toggle on.
    replyApprovalsDefault = false,

    -- Phrases that mark a prompt as computer-use / computer-control
    computerUseKeywords = {
        "computer use",
        "computer-use",
        "computer control",
        "computer-control",
        "control your computer",
        "control your mac",
        "use your computer",
        "your computer",
        "screen control",
        "desktop control",
        "take control",
        "interact with your computer",
        "control the computer",
        "using your computer",
        "access your computer",
    },

    -- Persist menu toggles here (created on first change)
    prefsPath = hs.configdir .. "/allowsmith.json",
}

-- ============================================================================
-- Internal State
-- ============================================================================

local tripGuardrail
local updateMenubar
local syncTimerState

local state = {
    enabled       = CONFIG.enabledOnStart,
    notifyOnClick = CONFIG.notifyOnClickDefault,
    computerUse   = CONFIG.computerUseDefault,
    otherApprovals = CONFIG.otherApprovalsDefault,
    guardrails    = CONFIG.guardrailsDefault,
    browserApprovals = CONFIG.browserApprovalsDefault,
    replyApprovals = CONFIG.replyApprovalsDefault,
    recentClicks  = {},
    -- Per-label enable flags (menu toggles)
    enabledButtons = {},
    lastClickTime = 0,
    pollTimer     = nil,
    appWatcher    = nil,
    menubar       = nil,
}

for _, label in ipairs(CONFIG.buttonPriority) do
    state.enabledButtons[label] = true
end

-- ============================================================================
-- Helpers
-- ============================================================================

local function isTargetApp(app)
    if not app then return false end
    local bundle = app:bundleID() or ""
    for _, bid in ipairs(CONFIG.targetBundleIDs or {}) do
        if bundle == bid then
            return true
        end
    end
    -- Muse WebKit helpers share the Muse.app path but may have empty/different bundles
    local okPath, path = pcall(function() return app:path() end)
    path = (okPath and path) or ""
    if type(path) == "string" and (path:find("/Applications/Muse.app/", 1, true) or path == "/Applications/Muse.app") then
        return true
    end
    local name = app:name() or ""
    for _, target in ipairs(CONFIG.targetAppNames) do
        if CONFIG.matchSubstrings then
            if string.find(name:lower(), target:lower(), 1, true) then
                return true
            end
        else
            if name == target then
                return true
            end
        end
    end
    return false
end

local function isBrowserApp(app)
    if not app then return false end
    local bundle = app:bundleID() or ""
    for _, bid in ipairs(CONFIG.browserBundleIDs or {}) do
        if bundle == bid then
            return true
        end
    end
    return false
end

local function getTargetApps()
    local matches = {}
    for _, app in ipairs(hs.application.runningApplications()) do
        if isTargetApp(app) then
            table.insert(matches, app)
        elseif state.browserApprovals and isBrowserApp(app) then
            table.insert(matches, app)
        end
    end
    return matches
end

local function isAnyTargetAppRunning()
    return #getTargetApps() > 0
end

local function safeAttr(elem, attr)
    local ok, val = pcall(function() return elem:attributeValue(attr) end)
    if ok then return val end
    return nil
end

local function normalizeLabel(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("%s+", " "):match("^%s*(.-)%s*$") or "")
end

local function labelsMatch(candidate, label)
    candidate = normalizeLabel(candidate)
    label = normalizeLabel(label)
    if candidate == label then return true end
    -- Muse sometimes uses a curly apostrophe in Don't reply.
    local plainCandidate = candidate:gsub("’", "'"):gsub("‘", "'")
    local plainLabel = label:gsub("’", "'"):gsub("‘", "'")
    if plainCandidate == plainLabel then return true end
    -- Split buttons can append a chevron or other non-word suffix.
    if plainCandidate:sub(1, #plainLabel) == plainLabel then
        local rest = plainCandidate:sub(#plainLabel + 1)
        if rest ~= "" and not rest:match("[%w]") then
            return true
        end
    end
    return false
end

local function getPriorityIndex(...)
    for idx, label in ipairs(CONFIG.buttonPriority) do
        local enabled = state.enabledButtons[label] ~= false
        if label == "Reply" then
            enabled = state.replyApprovals
        end
        if enabled then
            for i = 1, select("#", ...) do
                local candidate = normalizeLabel(select(i, ...))
                if labelsMatch(candidate, label) then
                    return idx, label
                end
            end
        end
    end
    return nil
end

local function loadPrefs()
    local f = io.open(CONFIG.prefsPath, "r")
    if not f then return end
    local body = f:read("*a")
    f:close()
    if not body or body == "" then return end
    local ok, data = pcall(hs.json.decode, body)
    if not ok or type(data) ~= "table" then return end
    if type(data.enabled) == "boolean" then state.enabled = data.enabled end
    if type(data.notifyOnClick) == "boolean" then state.notifyOnClick = data.notifyOnClick end
    if type(data.computerUse) == "boolean" then state.computerUse = data.computerUse end
    if type(data.otherApprovals) == "boolean" then state.otherApprovals = data.otherApprovals end
    if type(data.guardrails) == "boolean" then state.guardrails = data.guardrails end
    if type(data.browserApprovals) == "boolean" then state.browserApprovals = data.browserApprovals end
    if type(data.replyApprovals) == "boolean" then state.replyApprovals = data.replyApprovals end
    if type(data.enabledButtons) == "table" then
        for _, label in ipairs(CONFIG.buttonPriority) do
            if type(data.enabledButtons[label]) == "boolean" then
                state.enabledButtons[label] = data.enabledButtons[label]
            end
        end
    end
end

local function savePrefs()
    local payload = {
        enabled = state.enabled,
        notifyOnClick = state.notifyOnClick,
        computerUse = state.computerUse,
        otherApprovals = state.otherApprovals,
        guardrails = state.guardrails,
        browserApprovals = state.browserApprovals,
        replyApprovals = state.replyApprovals,
        enabledButtons = state.enabledButtons,
    }
    local ok, encoded = pcall(hs.json.encode, payload, true)
    if not ok or not encoded then return end
    local f = io.open(CONFIG.prefsPath, "w")
    if not f then return end
    f:write(encoded)
    f:close()
end

-- Collect visible label text from a button and its immediate children
local function buttonLabels(elem)
    local labels = {}
    local function add(v)
        v = normalizeLabel(v)
        if v ~= "" then table.insert(labels, v) end
    end
    add(safeAttr(elem, "AXTitle"))
    add(safeAttr(elem, "AXDescription"))
    add(safeAttr(elem, "AXValue"))
    add(safeAttr(elem, "AXLabel"))
    local children = safeAttr(elem, "AXChildren")
    if type(children) == "table" then
        for _, child in ipairs(children) do
            local role = safeAttr(child, "AXRole")
            if role == "AXStaticText" or role == "AXHeading" then
                add(safeAttr(child, "AXValue"))
                add(safeAttr(child, "AXTitle"))
                add(safeAttr(child, "AXDescription"))
            end
        end
    end
    return labels
end

local function containsWholeWord(haystack, needle)
    if needle == "" then return false end
    local lower = haystack:lower()
    local n = needle:lower()
    local pos = 1
    while true do
        local found = string.find(lower, n, pos, true)
        if not found then return false end
        local before = found == 1 and "" or lower:sub(found - 1, found - 1)
        local afterIdx = found + #n
        local after = afterIdx > #lower and "" or lower:sub(afterIdx, afterIdx)
        local boundaryBefore = before == "" or not before:match("[%w]")
        local boundaryAfter = after == "" or not after:match("[%w]")
        if boundaryBefore and boundaryAfter then
            return true
        end
        pos = found + 1
    end
end

local function promptFingerprint(dialogText)
    local text = (dialogText or ""):lower():gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return text:sub(1, 180)
end

tripGuardrail = function(reason, detail)
    state.enabled = false
    state.recentClicks = {}
    savePrefs()
    updateMenubar()
    syncTimerState()
    local shown = detail or reason
    if #shown > 180 then shown = shown:sub(1, 180) .. "…" end
    hs.printf("[Allowsmith] Guardrail pause: %s | %s", reason, shown)
    hs.alert.show("Allowsmith paused: " .. reason, 3.0)
    hs.notify.new({
        title = "Allowsmith paused",
        informativeText = reason .. "\n" .. shown,
    }):send()
end

local function recordApproval(dialogText)
    local now = hs.timer.secondsSinceEpoch()
    table.insert(state.recentClicks, {
        at = now,
        fingerprint = promptFingerprint(dialogText),
    })
    local kept = {}
    local oldest = now - math.max(CONFIG.rateLimitWindowSeconds, CONFIG.repeatWindowSeconds)
    for _, click in ipairs(state.recentClicks) do
        if click.at >= oldest then
            table.insert(kept, click)
        end
    end
    state.recentClicks = kept
end

local function guardrailBlocks(dialogText, buttonLabel)
    if not state.guardrails then
        return false, nil
    end

    local now = hs.timer.secondsSinceEpoch()
    local recent = 0
    local repeats = 0
    local fingerprint = promptFingerprint(dialogText)
    for _, click in ipairs(state.recentClicks) do
        if (now - click.at) <= CONFIG.rateLimitWindowSeconds then
            recent = recent + 1
        end
        if click.fingerprint == fingerprint and (now - click.at) <= CONFIG.repeatWindowSeconds then
            repeats = repeats + 1
        end
    end
    if recent >= CONFIG.rateLimitMaxClicks then
        return true, "too many approvals in " .. CONFIG.rateLimitWindowSeconds .. " seconds"
    end
    if repeats >= CONFIG.repeatLimit then
        return true, "same prompt repeated " .. CONFIG.repeatLimit .. " times"
    end

    for _, blocked in ipairs(CONFIG.blocklist) do
        -- Reply prompts often say "send this email". Keep Send as an Allow guardrail.
        local skipForReply = buttonLabel == "Reply" and blocked:lower() == "send"
        if blocked ~= "" and not skipForReply and containsWholeWord(dialogText, blocked) then
            return true, "blocked by keyword: " .. blocked
        end
    end
    return false, nil
end

local function textPassesFilters(combinedText)
    if #CONFIG.allowlist > 0 then
        local matched = false
        for _, allowed in ipairs(CONFIG.allowlist) do
            if allowed ~= "" and containsWholeWord(combinedText, allowed) then
                matched = true
                break
            end
        end
        if not matched then
            return false, "no allowlist keyword matched"
        end
    end

    return true, nil
end

local function collectText(rootElem, maxNodes, maxDepth)
    local chunks = {}
    local queue = { { elem = rootElem, depth = 0 } }
    local head = 1
    local visited = 0
    while head <= #queue and visited < maxNodes do
        local current = queue[head]
        head = head + 1
        visited = visited + 1
        local role = safeAttr(current.elem, "AXRole")
        if role == "AXStaticText" or role == "AXTextArea" or role == "AXHeading" then
            for _, attr in ipairs({ "AXValue", "AXTitle", "AXDescription" }) do
                local v = safeAttr(current.elem, attr)
                if type(v) == "string" and v ~= "" then
                    table.insert(chunks, v)
                end
            end
        end
        if current.depth < maxDepth then
            local children = safeAttr(current.elem, "AXChildren")
            if type(children) == "table" then
                for _, child in ipairs(children) do
                    table.insert(queue, { elem = child, depth = current.depth + 1 })
                end
            end
        end
    end
    return table.concat(chunks, " ")
end

-- Local dialog text only: the approval button plus nearby prompt captions.
-- Sibling buttons are ignored so the chat composer "Send" control cannot trip
-- Guardrails. Huge scroll/chat blobs are skipped the same way.
local function localDialogText(buttonElem)
    local chunks = {}
    local total = 0
    local function add(v)
        if type(v) ~= "string" or v == "" or #v > 400 then return end
        if total + #v > 1200 then return end
        table.insert(chunks, v)
        total = total + #v
    end

    for _, lab in ipairs(buttonLabels(buttonElem)) do
        add(lab)
    end

    local node = buttonElem
    for _ = 1, 6 do
        local parent = safeAttr(node, "AXParent")
        if not parent then break end
        local role = safeAttr(parent, "AXRole") or ""
        if role == "AXWindow" or role == "AXApplication" then
            break
        end
        if role == "AXSheet" or role == "AXDialog" or role == "AXPopover" then
            local sheetText = collectText(parent, 80, 4)
            if #sheetText > 0 then
                return sheetText:sub(1, 1200)
            end
        end
        -- Skip deep scroll areas (chat history) and crowded containers
        if role ~= "AXScrollArea" then
            local siblings = safeAttr(parent, "AXChildren") or {}
            if #siblings > 16 then
                break
            end
            for _, sib in ipairs(siblings) do
                local srole = safeAttr(sib, "AXRole")
                if srole == "AXStaticText" or srole == "AXHeading" then
                    add(safeAttr(sib, "AXValue"))
                    add(safeAttr(sib, "AXTitle"))
                    add(safeAttr(sib, "AXDescription"))
                end
            end
        end
        node = parent
    end

    return table.concat(chunks, " ")
end

local function hostIsMuse(host)
    host = (host or ""):lower():gsub("^www%.", "")
    for _, museHost in ipairs(CONFIG.museWebHosts or {}) do
        if host == museHost or host:sub(-(#museHost + 1)) == ("." .. museHost) then
            return true
        end
    end
    return false
end

local function urlIsMuse(url)
    if type(url) ~= "string" or url == "" then return false end
    local lower = url:lower()
    local host = lower:match("^https?://([^/%s]+)") or lower:match("^([^/%s]+)")
    if not host then return false end
    host = host:gsub(":%d+$", "")
    return hostIsMuse(host)
end

local function windowIsMuse(win)
    local queue = { { elem = win, depth = 0 } }
    local head, visited = 1, 0
    while head <= #queue and visited < 400 do
        local current = queue[head]
        head = head + 1
        visited = visited + 1
        local role = safeAttr(current.elem, "AXRole") or ""
        if role == "AXTextField" or role == "AXComboBox" then
            local value = safeAttr(current.elem, "AXValue")
            if urlIsMuse(value) then
                return true
            end
        end
        if role == "AXWebArea" then
            local title = normalizeLabel(safeAttr(current.elem, "AXTitle") or "")
            local document = safeAttr(current.elem, "AXDocument") or safeAttr(current.elem, "AXURL")
            if title == "Muse" or urlIsMuse(document) then
                return true
            end
        end
        local document = safeAttr(current.elem, "AXDocument")
        if urlIsMuse(document) then
            return true
        end
        if current.depth < 12 then
            local children = safeAttr(current.elem, "AXChildren")
            if type(children) == "table" then
                for _, child in ipairs(children) do
                    table.insert(queue, { elem = child, depth = current.depth + 1 })
                end
            end
        end
    end
    return false
end

local function hasNearbyDeny(buttonElem)
    local node = buttonElem
    for _ = 1, 5 do
        local parent = safeAttr(node, "AXParent")
        if not parent then return false end
        local children = safeAttr(parent, "AXChildren") or {}
        for _, sib in ipairs(children) do
            local role = safeAttr(sib, "AXRole")
            if role == "AXButton" or role == "AXLink" then
                for _, lab in ipairs(buttonLabels(sib)) do
                    if lab == "Deny" then
                        return true
                    end
                end
            end
        end
        node = parent
    end
    return false
end

local function hasNearbyDontReply(buttonElem)
    local node = buttonElem
    for _ = 1, 4 do
        local parent = safeAttr(node, "AXParent")
        if not parent then return false end
        local role = safeAttr(parent, "AXRole") or ""
        if role == "AXWindow" or role == "AXApplication" or role == "AXWebArea" or role == "AXScrollArea" then
            return false
        end
        local queue = { parent }
        local head, visited = 1, 0
        while head <= #queue and visited < 40 do
            local elem = queue[head]
            head = head + 1
            visited = visited + 1
            if safeAttr(elem, "AXRole") == "AXButton" or safeAttr(elem, "AXRole") == "AXLink" then
                for _, lab in ipairs(buttonLabels(elem)) do
                    if labelsMatch(lab, "Don't reply") then
                        return true
                    end
                end
            end
            local children = safeAttr(elem, "AXChildren") or {}
            for _, child in ipairs(children) do
                table.insert(queue, child)
            end
        end
        node = parent
    end
    return false
end

local function looksLikeBrowserPrompt(dialogText)
    local lower = (dialogText or ""):lower()
    return lower:find("allow ", 1, true) ~= nil
        or lower:find("permission", 1, true) ~= nil
        or lower:find("approval required", 1, true) ~= nil
        or lower:find("browser task", 1, true) ~= nil
        or lower:find("allow for this task", 1, true) ~= nil
        or lower:find("allow once", 1, true) ~= nil
end

local function isComputerUsePrompt(dialogText)
    local lower = (dialogText or ""):lower()
    for _, phrase in ipairs(CONFIG.computerUseKeywords) do
        if phrase ~= "" and lower:find(phrase, 1, true) then
            return true
        end
    end
    return false
end

local function categoryAllows(dialogText)
    if isComputerUsePrompt(dialogText) then
        if not state.computerUse then
            return false, "computer-use category disabled"
        end
        return true, "computer_use"
    end
    if not state.otherApprovals then
        return false, "other-approvals category disabled"
    end
    return true, "other"
end

-- ============================================================================
-- Accessibility Tree Traversal
-- ============================================================================

-- Find the highest-priority matching approval button inside a container.
local function findApprovalButton(rootElem, maxDepth, maxNodes)
    maxDepth = maxDepth or CONFIG.maxTraversalDepth
    maxNodes = maxNodes or CONFIG.maxNodesPerWindow
    local queue = { { elem = rootElem, depth = 0 } }
    local head = 1
    local visitedCount = 0
    local bestMatch = nil

    while head <= #queue and visitedCount < maxNodes do
        local current = queue[head]
        head = head + 1
        visitedCount = visitedCount + 1

        local elem = current.elem
        local depth = current.depth
        local role = safeAttr(elem, "AXRole")

        if role == "AXButton" or role == "AXLink" or role == "AXCheckBox" or role == "AXPopUpButton" or role == "AXMenuButton" then
            local enabled = safeAttr(elem, "AXEnabled")
            if enabled ~= false then
                local labels = buttonLabels(elem)
                local prio, matchedLabel = getPriorityIndex(table.unpack(labels))
                if matchedLabel == "Reply" and not hasNearbyDontReply(elem) then
                    prio = nil
                end
                if prio and (not bestMatch or prio < bestMatch.priority) then
                    bestMatch = {
                        elem     = elem,
                        priority = prio,
                        label    = matchedLabel or labels[1] or "",
                    }
                end
            end
        end

        if depth < maxDepth then
            local children = safeAttr(elem, "AXChildren")
            if type(children) == "table" then
                for _, child in ipairs(children) do
                    table.insert(queue, { elem = child, depth = depth + 1 })
                end
            end
        end
    end

    return bestMatch
end

local function inspectAndApproveApp(app)
    local axApp = hs.axuielement.applicationElement(app)
    if not axApp then return false end

    -- Enable accessibility tree exposure for Electron/Chromium if needed
    pcall(function() axApp:setAttributeValue("AXManualAccessibility", true) end)

    local browser = isBrowserApp(app) and not isTargetApp(app)
    local maxDepth = browser and CONFIG.browserMaxTraversalDepth or CONFIG.maxTraversalDepth
    local maxNodes = browser and CONFIG.browserMaxNodesPerWindow or CONFIG.maxNodesPerWindow

    local containers = {}
    local windows = safeAttr(axApp, "AXWindows")
    if type(windows) == "table" then
        for _, win in ipairs(windows) do
            if (not browser) or windowIsMuse(win) then
                local sheets = safeAttr(win, "AXSheets")
                if type(sheets) == "table" then
                    for _, sheet in ipairs(sheets) do
                        table.insert(containers, sheet)
                    end
                end
                table.insert(containers, win)
            end
        end
    end

    local focusedWin = safeAttr(axApp, "AXFocusedWindow")
    if focusedWin and ((not browser) or windowIsMuse(focusedWin)) then
        table.insert(containers, 1, focusedWin)
    end

    for _, container in ipairs(containers) do
        local match = findApprovalButton(container, maxDepth, maxNodes)
        if match then
            local dialogText = localDialogText(match.elem)
            local catOk, catInfo = categoryAllows(dialogText)
            local allowed, reason = catOk, catInfo
            if match.label == "Reply" then
                if not state.replyApprovals then
                    allowed, reason = false, "reply prompts disabled"
                elseif not hasNearbyDontReply(match.elem) then
                    allowed, reason = false, "reply prompt missing Don't reply"
                else
                    allowed, reason, catInfo = true, nil, "reply"
                end
            elseif allowed and browser then
                if not hasNearbyDeny(match.elem) then
                    allowed, reason = false, "browser prompt missing Deny"
                elseif not looksLikeBrowserPrompt(dialogText) then
                    allowed, reason = false, "browser text is not a Muse prompt"
                end
            end
            if allowed then
                local blocked, blockReason = guardrailBlocks(dialogText, match.label)
                if blocked then
                    tripGuardrail(blockReason, dialogText)
                    return false
                end
                allowed, reason = textPassesFilters(dialogText)
            end
            if allowed then
                local ok, err = pcall(function()
                    return match.elem:performAction("AXPress")
                end)
                if ok then
                    state.lastClickTime = hs.timer.secondsSinceEpoch()
                    if state.guardrails then
                        recordApproval(dialogText)
                    end
                    hs.printf(
                        "[Allowsmith] Clicked '%s' (%s) in %s",
                        match.label,
                        tostring(catInfo),
                        app:name() or (browser and "browser" or "Muse")
                    )
                    if state.notifyOnClick then
                        hs.alert.show("Clicked: " .. match.label, 1.0)
                    end
                    return true
                else
                    hs.printf("[Allowsmith] AXPress failed: %s", tostring(err))
                end
            else
                hs.printf(
                    "[Allowsmith] Skipped '%s' (%s) dialogText=%q",
                    match.label,
                    reason,
                    dialogText:sub(1, 240)
                )
            end
        end
    end

    return false
end

-- ============================================================================
-- Polling & Lifecycle Management
-- ============================================================================

local function pollTick()
    if not state.enabled then return end

    local now = hs.timer.secondsSinceEpoch()
    if (now - state.lastClickTime) < CONFIG.cooldownSeconds then
        return
    end

    local apps = getTargetApps()
    if #apps == 0 then
        -- Stop timer automatically if Muse is no longer running
        if state.pollTimer then
            state.pollTimer:stop()
        end
        return
    end

    for _, app in ipairs(apps) do
        if inspectAndApproveApp(app) then
            break -- Respect cooldown after a successful click
        end
    end
end

syncTimerState = function()
    if not state.pollTimer then
        state.pollTimer = hs.timer.new(CONFIG.pollIntervalSeconds, pollTick)
    end

    if state.enabled and isAnyTargetAppRunning() then
        if not state.pollTimer:running() then
            state.pollTimer:start()
        end
    else
        if state.pollTimer:running() then
            state.pollTimer:stop()
        end
    end
end

-- ============================================================================
-- Debug Helper
-- ============================================================================

-- Call `debugDumpMuseButtons()` in the Hammerspoon Console (or via Menubar)
-- to inspect visible AXButton titles/descriptions if Meta updates Muse's UI.
function debugDumpMuseButtons()
    local apps = getTargetApps()
    if #apps == 0 then
        hs.printf("[Allowsmith] No running Muse app or browser Muse windows found.")
        return
    end

    for _, app in ipairs(apps) do
        local appName = app:name() or "Unknown"
        local axApp = hs.axuielement.applicationElement(app)
        if axApp then
            pcall(function() axApp:setAttributeValue("AXManualAccessibility", true) end)
            local windows = safeAttr(axApp, "AXWindows") or {}
            hs.printf("[Allowsmith] App: %s (PID %d) - %d window(s)", appName, app:pid(), #windows)

            local browser = isBrowserApp(app) and not isTargetApp(app)
            local maxDepth = browser and CONFIG.browserMaxTraversalDepth or CONFIG.maxTraversalDepth
            local maxNodes = browser and CONFIG.browserMaxNodesPerWindow or CONFIG.maxNodesPerWindow

            for wIdx, win in ipairs(windows) do
                local winTitle = safeAttr(win, "AXTitle") or "<untitled>"
                if browser and not windowIsMuse(win) then
                    hs.printf("  Window %d: %s (skipped, not muse.ai)", wIdx, winTitle)
                else
                    hs.printf("  Window %d: %s", wIdx, winTitle)

                    local queue = { { elem = win, depth = 0 } }
                    local head = 1
                    local count = 0
                    while head <= #queue and count < maxNodes do
                        local curr = queue[head]
                        head = head + 1
                        count = count + 1
                        local role = safeAttr(curr.elem, "AXRole")
                        if role == "AXButton" or role == "AXLink" or role == "AXPopUpButton" or role == "AXMenuButton" then
                            local labels = buttonLabels(curr.elem)
                            hs.printf("    [%s] labels=%s", role, hs.inspect(labels))
                        end
                        if curr.depth < maxDepth then
                            local children = safeAttr(curr.elem, "AXChildren") or {}
                            for _, c in ipairs(children) do
                                table.insert(queue, { elem = c, depth = curr.depth + 1 })
                            end
                        end
                    end
                end
            end
        end
    end
end

-- UI: Menubar & Global Hotkey
-- ============================================================================

updateMenubar = function()
    if not state.menubar then return end
    if state.enabled then
        if state.guardrails then
            state.menubar:setTitle("Allowsmith: ON")
            state.menubar:setTooltip("Allowsmith ON with guardrails — click for options (⌘⌥⇧M)")
        else
            state.menubar:setTitle("Allowsmith: AUTO")
            state.menubar:setTooltip("Allowsmith fully autonomous — click for options (⌘⌥⇧M)")
        end
    else
        state.menubar:setTitle("Allowsmith: OFF")
        state.menubar:setTooltip("Allowsmith paused — click for options (⌘⌥⇧M)")
    end
end

local function toggleWatcher()
    state.enabled = not state.enabled
    if state.enabled then
        state.recentClicks = {}
    end
    savePrefs()
    updateMenubar()
    syncTimerState()

    if state.enabled then
        hs.alert.show(state.guardrails and "Allowsmith: ON" or "Allowsmith: AUTO", 1.5)
    else
        hs.alert.show("Allowsmith: PAUSED", 1.5)
    end
end

local function toggleButton(label)
    state.enabledButtons[label] = not state.enabledButtons[label]
    savePrefs()
    local status = state.enabledButtons[label] and "ON" or "OFF"
    hs.alert.show(label .. ": " .. status, 1.2)
end

local function toggleNotify()
    state.notifyOnClick = not state.notifyOnClick
    savePrefs()
    hs.alert.show(
        state.notifyOnClick and "Click alerts: ON" or "Click alerts: OFF",
        1.2
    )
end

local function toggleComputerUse()
    state.computerUse = not state.computerUse
    savePrefs()
    hs.alert.show(
        state.computerUse and "Computer use: ON" or "Computer use: OFF",
        1.2
    )
end

local function toggleOtherApprovals()
    state.otherApprovals = not state.otherApprovals
    savePrefs()
    hs.alert.show(
        state.otherApprovals and "Other approvals: ON" or "Other approvals: OFF",
        1.2
    )
end

local function toggleGuardrails()
    state.guardrails = not state.guardrails
    state.recentClicks = {}
    savePrefs()
    updateMenubar()
    if state.guardrails then
        hs.alert.show("Guardrails: ON", 1.2)
    else
        hs.alert.show("Guardrails: OFF — fully autonomous", 1.8)
    end
end

local function toggleBrowserApprovals()
    state.browserApprovals = not state.browserApprovals
    savePrefs()
    syncTimerState()
    hs.alert.show(
        state.browserApprovals and "Browser Muse: ON" or "Browser Muse: OFF",
        1.2
    )
end

local function toggleReplyApprovals()
    state.replyApprovals = not state.replyApprovals
    savePrefs()
    hs.alert.show(
        state.replyApprovals and "Reply prompts: ON" or "Reply prompts: OFF",
        1.2
    )
end

local function buildMenu()
    local items = {
        {
            title = "Allowsmith Enabled",
            checked = state.enabled,
            fn = toggleWatcher,
        },
        {
            title = "Notify on click",
            checked = state.notifyOnClick,
            fn = toggleNotify,
        },
        {
            title = "Guardrails",
            checked = state.guardrails,
            fn = toggleGuardrails,
        },
        {
            title = "Browser Muse",
            checked = state.browserApprovals,
            fn = toggleBrowserApprovals,
        },
        {
            title = "Reply prompts",
            checked = state.replyApprovals,
            fn = toggleReplyApprovals,
        },
        { title = "-" },
        { title = "Approval kinds:", disabled = true },
        {
            title = "Computer use",
            checked = state.computerUse,
            fn = toggleComputerUse,
        },
        {
            title = "Other approvals",
            checked = state.otherApprovals,
            fn = toggleOtherApprovals,
        },
        { title = "-" },
        { title = "Button labels:", disabled = true },
    }

    for _, label in ipairs(CONFIG.buttonPriority) do
        if label ~= "Reply" then
            table.insert(items, {
                title = label,
                checked = state.enabledButtons[label] ~= false,
                fn = function() toggleButton(label) end,
            })
        end
    end

    table.insert(items, { title = "-" })
    table.insert(items, {
            title = "Debug: Dump Muse Buttons…",
        fn = function()
            debugDumpMuseButtons()
            hs.alert.show("Button dump written to Hammerspoon log (console not opened)", 2.0)
        end,
    })
    table.insert(items, {
        title = "Open prefs file…",
        fn = function()
            os.execute(string.format("open -R %q", CONFIG.prefsPath))
        end,
    })
    table.insert(items, {
        title = "Reload Hammerspoon Config",
        fn = function() hs.reload() end,
    })
    table.insert(items, { title = "-" })
    table.insert(items, {
        title = "Hotkey: ⌘⌥⇧M  ·  Muse app and muse.ai",
        disabled = true,
    })

    return items
end

local function initUI()
    state.menubar = hs.menubar.new()
    updateMenubar()
    state.menubar:setMenu(buildMenu)
    hs.hotkey.bind(CONFIG.hotkeyMods, CONFIG.hotkeyKey, toggleWatcher)
end

-- ============================================================================
-- Initialization
-- ============================================================================

loadPrefs()

state.appWatcher = hs.application.watcher.new(function(appName, eventType, appObject)
    if eventType == hs.application.watcher.launched or
       eventType == hs.application.watcher.terminated then
        if isTargetApp(appObject) or (state.browserApprovals and isBrowserApp(appObject)) then
            syncTimerState()
        end
    end
end)

initUI()
state.appWatcher:start()
syncTimerState()

hs.printf("[Allowsmith] Loaded (enabled=%s)", tostring(state.enabled))
