---@diagnostic disable: undefined-global
local helpers = {}

-- Wrapper function that handles window parameter boilerplate
local function withFocusedWindow(fn)
  return function(win)
    win = win or hs.window.focusedWindow()
    if not win then return nil end
    return fn(win)
  end
end

function helpers.framesEqual(frame1, frame2, tolerance)
  tolerance = tolerance or 5
  return (math.abs(frame1.x - frame2.x) <= tolerance and
          math.abs(frame1.y - frame2.y) <= tolerance and
          math.abs(frame1.w - frame2.w) <= tolerance and
          math.abs(frame1.h - frame2.h) <= tolerance)
end

helpers.isMaximized = withFocusedWindow(function(win)
  return helpers.framesEqual(win:frame(), win:screen():frame())
end)

function helpers.snap(win, x, y, w, h)
  if not win then return end
  local sf = win:screen():frame()
  win:setFrame({
    x = sf.x + (sf.w * x),
    y = sf.y + (sf.h * y),
    w = sf.w * w,
    h = sf.h * h
  })
end

helpers.getTopCenterFrame = withFocusedWindow(function(win)
  local sf = win:screen():frame()
  local aspect = sf.w / sf.h
  local targetW = (aspect > 2.0) and 0.50 or 0.75
  local targetX = (1.0 - targetW) / 2.0

  return {
    x = sf.x + (sf.w * targetX),
    y = sf.y,
    w = sf.w * targetW,
    h = sf.h * 0.80
  }
end)

helpers.getLeftHalfFrame = withFocusedWindow(function(win)
  local sf = win:screen():frame()
  return {
    x = sf.x,
    y = sf.y,
    w = sf.w * 0.5,
    h = sf.h
  }
end)

helpers.getRightHalfFrame = withFocusedWindow(function(win)
  local sf = win:screen():frame()
  return {
    x = sf.x + (sf.w * 0.5),
    y = sf.y,
    w = sf.w * 0.5,
    h = sf.h
  }
end)

helpers.getLeftThirdFrame = withFocusedWindow(function(win)
  local sf = win:screen():frame()
  return {
    x = sf.x,
    y = sf.y,
    w = sf.w * (1/3),
    h = sf.h
  }
end)

helpers.getMiddleThirdFrame = withFocusedWindow(function(win)
  local sf = win:screen():frame()
  return {
    x = sf.x + (sf.w * (1/3)),
    y = sf.y,
    w = sf.w * (1/3),
    h = sf.h
  }
end)

helpers.getRightThirdFrame = withFocusedWindow(function(win)
  local sf = win:screen():frame()
  return {
    x = sf.x + (sf.w * (2/3)),
    y = sf.y,
    w = sf.w * (1/3),
    h = sf.h
  }
end)

helpers.getLeftTwoThirdsFrame = withFocusedWindow(function(win)
  local sf = win:screen():frame()
  return {
    x = sf.x,
    y = sf.y,
    w = sf.w * (2/3),
    h = sf.h
  }
end)

helpers.getRightTwoThirdsFrame = withFocusedWindow(function(win)
  local sf = win:screen():frame()
  return {
    x = sf.x + (sf.w * (1/3)),
    y = sf.y,
    w = sf.w * (2/3),
    h = sf.h
  }
end)

-- Size ratios for resize cycling (ordered from smallest to largest)
local SIZE_RATIOS = { 1/3, 1/2, 2/3 }

-- Tolerance for frame comparisons
local TOLERANCE = 5

-- Check if window is flush against left or right edge of screen
-- Returns "left", "right", or nil if not flush
helpers.getFlushSide = withFocusedWindow(function(win)
  local f = win:frame()
  local sf = win:screen():frame()

  local flushLeft = math.abs(f.x - sf.x) <= TOLERANCE
  local flushRight = math.abs((f.x + f.w) - (sf.x + sf.w)) <= TOLERANCE

  if flushLeft and not flushRight then
    return "left"
  elseif flushRight and not flushLeft then
    return "right"
  end
  return nil
end)

-- Determine which side of the screen a window is on (by center position)
helpers.getWindowSide = withFocusedWindow(function(win)
  local f = win:frame()
  local sf = win:screen():frame()
  local winCenter = f.x + (f.w / 2)
  local screenCenter = sf.x + (sf.w / 2)
  return winCenter < screenCenter and "left" or "right"
end)

-- Get the current size ratio of a window (as fraction of screen width)
helpers.getWindowSizeRatio = withFocusedWindow(function(win)
  local f = win:frame()
  local sf = win:screen():frame()
  return f.w / sf.w
end)

-- Find the closest matching size ratio
local function findClosestSizeIndex(ratio)
  local closest = 1
  local minDiff = math.abs(ratio - SIZE_RATIOS[1])
  for i, r in ipairs(SIZE_RATIOS) do
    local diff = math.abs(ratio - r)
    if diff < minDiff then
      minDiff = diff
      closest = i
    end
  end
  return closest
end

-- Get frame for a given side and size ratio
function helpers.getFrameForSideAndSize(win, side, ratio)
  local sf = win:screen():frame()
  if ratio >= 1 then
    return { x = sf.x, y = sf.y, w = sf.w, h = sf.h }
  end
  local x = (side == "left") and sf.x or (sf.x + sf.w * (1 - ratio))
  return { x = x, y = sf.y, w = sf.w * ratio, h = sf.h }
end

-- Logger for debugging
local log = hs.logger.new('helpers', 'debug')

-- Move window to the specified side
-- If not flush, snap to target side at half width
-- If already a half flush on target side, narrow to a third on that side
-- If otherwise flush on target side, move to adjacent monitor (keeping ratio)
-- If flush on the opposite side, move to the target side (keeping ratio)
-- So repeated presses walk: half -> third -> (third columns) -> next monitor.
-- Hyprland mirrors this for floating windows: dot_config/hypr/floating_snap.lua.
function helpers.moveToSide(targetSide)
  return withFocusedWindow(function(win)
    local screen = win:screen()
    local sf = screen:frame()
    local flushSide = helpers.getFlushSide(win)
    local ratio = helpers.getWindowSizeRatio(win)

    log.df("moveToSide: targetSide=%s, flushSide=%s, ratio=%.2f",
      targetSide, flushSide or "nil", ratio)

    -- Third-width windows step through left -> center -> right thirds before
    -- spilling onto the adjacent monitor.
    if math.abs(ratio - 1/3) <= 0.05 then
      local f = win:frame()
      local thirdW = sf.w * (1/3)
      local cols = { sf.x, sf.x + thirdW, sf.x + thirdW * 2 }  -- left, center, right

      -- Determine current column by left edge
      local col = 1
      for i, cx in ipairs(cols) do
        if math.abs(f.x - cx) <= TOLERANCE then col = i end
      end

      local newCol = col + (targetSide == "right" and 1 or -1)
      log.df("moveToSide: third-width, col=%d -> newCol=%d", col, newCol)

      if newCol >= 1 and newCol <= 3 then
        win:setFrame({ x = cols[newCol], y = f.y, w = thirdW, h = f.h })
      else
        -- Past the edge: move to adjacent monitor, entering from opposite edge
        local nextScreen = (targetSide == "left") and screen:toWest() or screen:toEast()
        if nextScreen then
          local nsf = nextScreen:frame()
          local x = (targetSide == "left") and (nsf.x + nsf.w * (2/3)) or nsf.x
          win:setFrame({ x = x, y = nsf.y, w = nsf.w * (1/3), h = nsf.h })
        end
      end
      return
    end

    if not flushSide then
      -- Not flush: snap to target side at half width (default)
      log.d("moveToSide: not flush, snapping to target side")
      local snapRatio = 0.5
      local x = (targetSide == "left") and sf.x or (sf.x + sf.w * (1 - snapRatio))
      win:setFrame({ x = x, y = sf.y, w = sf.w * snapRatio, h = sf.h })
    elseif flushSide == targetSide and math.abs(ratio - 1/2) <= 0.05 then
      -- Half already on the target side: narrow to a third there, keeping its
      -- vertical extent so a corner narrows into a corner third.
      log.d("moveToSide: half on target side, narrowing to a third")
      local f = win:frame()
      local thirdW = sf.w * (1/3)
      local x = (targetSide == "left") and sf.x or (sf.x + sf.w - thirdW)
      win:setFrame({ x = x, y = f.y, w = thirdW, h = f.h })
    elseif flushSide == targetSide then
      -- Already flush on target side: try to move to adjacent monitor
      local nextScreen = (targetSide == "left") and screen:toWest() or screen:toEast()
      if nextScreen then
        log.d("moveToSide: moving to adjacent monitor")
        local nsf = nextScreen:frame()
        local oppositeSide = (targetSide == "left") and "right" or "left"
        local x = (oppositeSide == "left") and nsf.x or (nsf.x + nsf.w * (1 - ratio))
        win:setFrame({ x = x, y = nsf.y, w = nsf.w * ratio, h = nsf.h })
      end
    else
      -- Flush on opposite side: move to the target side (keep ratio)
      log.d("moveToSide: moving to target side")
      local x = (targetSide == "left") and sf.x or (sf.x + sf.w * (1 - ratio))
      win:setFrame({ x = x, y = sf.y, w = sf.w * ratio, h = sf.h })
    end
  end)
end

helpers.moveWindowLeft = helpers.moveToSide("left")
helpers.moveWindowRight = helpers.moveToSide("right")

-- Resize window, cycling through SIZE_RATIOS
-- Only works if window is flush to left or right edge
-- direction: 1 for grow, -1 for shrink
function helpers.resizeWindow(direction)
  return withFocusedWindow(function(win)
    local flushSide = helpers.getFlushSide(win)

    -- Only allow resize if window is flush to an edge
    if not flushSide then
      log.d("resizeWindow: window not flush, ignoring")
      return
    end

    local screen = win:screen()
    local sf = screen:frame()

    local currentRatio = helpers.getWindowSizeRatio(win)
    local currentIndex = findClosestSizeIndex(currentRatio)

    log.df("resizeWindow: direction=%d, flushSide=%s, currentRatio=%.2f, currentIndex=%d",
      direction, flushSide, currentRatio, currentIndex)

    local newIndex = currentIndex + direction
    if newIndex < 1 then newIndex = 1 end
    if newIndex > #SIZE_RATIOS then newIndex = #SIZE_RATIOS end

    local newRatio = SIZE_RATIOS[newIndex]
    log.df("resizeWindow: newIndex=%d, newRatio=%.2f", newIndex, newRatio)

    -- Main window frame (stays flush to same side, keeps vertical size)
    local f = win:frame()
    local x = (flushSide == "left") and sf.x or (sf.x + sf.w * (1 - newRatio))
    win:setFrame({ x = x, y = f.y, w = sf.w * newRatio, h = f.h })
  end)
end

-- Width steps for the top-center position (fraction of screen width).
-- Includes both default top-center widths (0.50 wide-screen, 0.75 otherwise).
local TOP_CENTER_WIDTHS = { 0.50, 0.625, 0.75, 0.875, 1.0 }

-- Is the window in a top-center layout? Top-aligned, ~80% height, horizontally
-- centered. Width-agnostic on purpose so a widened top-center window still
-- qualifies (used for both resize dispatch and auto-hide detection).
helpers.isTopCentered = withFocusedWindow(function(win)
  local f = win:frame()
  local sf = win:screen():frame()
  local topAligned = math.abs(f.y - sf.y) <= TOLERANCE
  local heightMatch = math.abs(f.h - sf.h * 0.80) <= TOLERANCE
  local winCenter = f.x + (f.w / 2)
  local screenCenter = sf.x + (sf.w / 2)
  local centered = math.abs(winCenter - screenCenter) <= TOLERANCE
  return topAligned and heightMatch and centered
end)

local function findClosestWidthIndex(ratio)
  local closest = 1
  local minDiff = math.abs(ratio - TOP_CENTER_WIDTHS[1])
  for i, r in ipairs(TOP_CENTER_WIDTHS) do
    local diff = math.abs(ratio - r)
    if diff < minDiff then
      minDiff = diff
      closest = i
    end
  end
  return closest
end

-- Step the width of a top-center window, keeping it centered and top-aligned.
-- direction: 1 to grow, -1 to shrink.
function helpers.resizeTopCenter(direction)
  return withFocusedWindow(function(win)
    local sf = win:screen():frame()
    local idx = findClosestWidthIndex(helpers.getWindowSizeRatio(win))
    local newIdx = math.max(1, math.min(#TOP_CENTER_WIDTHS, idx + direction))
    local w = sf.w * TOP_CENTER_WIDTHS[newIdx]
    win:setFrame({
      x = sf.x + (sf.w - w) / 2,
      y = sf.y,
      w = w,
      h = sf.h * 0.80,
    })
  end)
end

-- Top-center windows resize centered; everything else keeps the edge-flush
-- cycling behaviour.
function helpers.growWindow()
  if helpers.isTopCentered() then
    helpers.resizeTopCenter(1)()
  else
    helpers.resizeWindow(1)()
  end
end

function helpers.shrinkWindow()
  if helpers.isTopCentered() then
    helpers.resizeTopCenter(-1)()
  else
    helpers.resizeWindow(-1)()
  end
end

-- Detect current window state
helpers.getCurrentState = withFocusedWindow(function(win)
  local f = win:frame()

  if helpers.framesEqual(f, helpers.getLeftThirdFrame(win)) then
    return "left_third"
  elseif helpers.framesEqual(f, helpers.getLeftHalfFrame(win)) then
    return "left_half"
  elseif helpers.framesEqual(f, helpers.getLeftTwoThirdsFrame(win)) then
    return "left_two_thirds"
  elseif helpers.framesEqual(f, helpers.getRightTwoThirdsFrame(win)) then
    return "right_two_thirds"
  elseif helpers.framesEqual(f, helpers.getRightHalfFrame(win)) then
    return "right_half"
  elseif helpers.framesEqual(f, helpers.getRightThirdFrame(win)) then
    return "right_third"
  end

  return nil
end)

-- Find a window in a specific region (frame)
function helpers.findWindowInRegion(targetFrame, excludeWin)
  excludeWin = excludeWin or hs.window.focusedWindow()
  if not excludeWin then return nil end

  local screen = excludeWin:screen()
  local windows = hs.window.visibleWindows()

  for _, win in ipairs(windows) do
    if win:id() ~= excludeWin:id() and win:screen():id() == screen:id() then
      if helpers.framesEqual(win:frame(), targetFrame) then
        return win
      end
    end
  end

  return nil
end

function helpers.moveFocused(frame)
  withFocusedWindow(function(win) win:setFrame(frame) end)()
end

-- Move window left in the state machine
helpers.moveLeft = withFocusedWindow(function(win)
  local state = helpers.getCurrentState(win)

  if state == "left_third" then
    -- Try to move to the monitor on the left
    local leftScreen = win:screen():toWest()
    if leftScreen then
      local sf = leftScreen:frame()
      win:setFrame({
        x = sf.x + (sf.w * (2/3)),
        y = sf.y,
        w = sf.w * (1/3),
        h = sf.h
      })
    end
    return
  elseif state == "left_half" then
    -- Move to left_third, check for window in right_half to expand to right_two_thirds
    win:setFrame(helpers.getLeftThirdFrame(win))
    local rightHalfWin = helpers.findWindowInRegion(helpers.getRightHalfFrame(win), win)
    if rightHalfWin then
      rightHalfWin:setFrame(helpers.getRightTwoThirdsFrame(rightHalfWin))
    end
  elseif state == "left_two_thirds" then
    -- Move to left_half, check for window in right_third to expand to right_half
    win:setFrame(helpers.getLeftHalfFrame(win))
    local rightThirdWin = helpers.findWindowInRegion(helpers.getRightThirdFrame(win), win)
    if rightThirdWin then
      rightThirdWin:setFrame(helpers.getRightHalfFrame(rightThirdWin))
    end
  elseif state == "right_two_thirds" then
    -- Move to left_two_thirds, check for window in left_third to move to right_third
    win:setFrame(helpers.getLeftTwoThirdsFrame(win))
    local leftThirdWin = helpers.findWindowInRegion(helpers.getLeftThirdFrame(win), win)
    if leftThirdWin then
      leftThirdWin:setFrame(helpers.getRightThirdFrame(leftThirdWin))
    end
  elseif state == "right_half" then
    -- Move to right_two_thirds, check for window in left_half to reduce to left_third
    win:setFrame(helpers.getRightTwoThirdsFrame(win))
    local leftHalfWin = helpers.findWindowInRegion(helpers.getLeftHalfFrame(win), win)
    if leftHalfWin then
      leftHalfWin:setFrame(helpers.getLeftThirdFrame(leftHalfWin))
    end
  elseif state == "right_third" then
    -- Move to right_half, check for window in left_two_thirds to reduce to left_half
    win:setFrame(helpers.getRightHalfFrame(win))
    local leftTwoThirdsWin = helpers.findWindowInRegion(helpers.getLeftTwoThirdsFrame(win), win)
    if leftTwoThirdsWin then
      leftTwoThirdsWin:setFrame(helpers.getLeftHalfFrame(leftTwoThirdsWin))
    end
  else
    -- Not in a known state, move to left_half as default
    win:setFrame(helpers.getLeftHalfFrame(win))
  end
end)

-- Move window right in the state machine
helpers.moveRight = withFocusedWindow(function(win)
  local state = helpers.getCurrentState(win)

  if state == "left_third" then
    -- Move to left_half, check for window in right_two_thirds to reduce to right_half
    win:setFrame(helpers.getLeftHalfFrame(win))
    local rightTwoThirdsWin = helpers.findWindowInRegion(helpers.getRightTwoThirdsFrame(win), win)
    if rightTwoThirdsWin then
      rightTwoThirdsWin:setFrame(helpers.getRightHalfFrame(rightTwoThirdsWin))
    end
  elseif state == "left_half" then
    -- Move to left_two_thirds, check for window in right_half to reduce to right_third
    win:setFrame(helpers.getLeftTwoThirdsFrame(win))
    local rightHalfWin = helpers.findWindowInRegion(helpers.getRightHalfFrame(win), win)
    if rightHalfWin then
      rightHalfWin:setFrame(helpers.getRightThirdFrame(rightHalfWin))
    end
  elseif state == "left_two_thirds" then
    -- Move to right_two_thirds, check for window in right_third to move to left_third
    win:setFrame(helpers.getRightTwoThirdsFrame(win))
    local rightThirdWin = helpers.findWindowInRegion(helpers.getRightThirdFrame(win), win)
    if rightThirdWin then
      rightThirdWin:setFrame(helpers.getLeftThirdFrame(rightThirdWin))
    end
  elseif state == "right_two_thirds" then
    -- Move to right_half, check for window in left_third to expand to left_half
    win:setFrame(helpers.getRightHalfFrame(win))
    local leftThirdWin = helpers.findWindowInRegion(helpers.getLeftThirdFrame(win), win)
    if leftThirdWin then
      leftThirdWin:setFrame(helpers.getLeftHalfFrame(leftThirdWin))
    end
  elseif state == "right_half" then
    -- Move to right_third, check for window in left_half to expand to left_two_thirds
    win:setFrame(helpers.getRightThirdFrame(win))
    local leftHalfWin = helpers.findWindowInRegion(helpers.getLeftHalfFrame(win), win)
    if leftHalfWin then
      leftHalfWin:setFrame(helpers.getLeftTwoThirdsFrame(leftHalfWin))
    end
  elseif state == "right_third" then
    -- Try to move to the monitor on the right
    local rightScreen = win:screen():toEast()
    if rightScreen then
      local sf = rightScreen:frame()
      win:setFrame({
        x = sf.x,
        y = sf.y,
        w = sf.w * (1/3),
        h = sf.h
      })
    end
    return
  else
    -- Not in a known state, move to right_half as default
    win:setFrame(helpers.getRightHalfFrame(win))
  end
end)

-- Pre-move frames saved when a window is sent to top-center, keyed by window id.
-- Lets ctrl+down restore the window to wherever it was before ctrl+up.
helpers.preTopCenterFrames = {}

-- "Win+Up": toggle between top-center and maximized
helpers.toggleTopCenterMaximize = withFocusedWindow(function(win)
  local centerFrame = helpers.getTopCenterFrame(win)

  -- If maximized, restore to top-center
  if helpers.isMaximized(win) then
    win:setFrame(centerFrame)
    return
  end

  -- Check if already in top-center (within 5 pixels tolerance)
  local f = win:frame()
  local isTopCenter = helpers.framesEqual(f, centerFrame)

  if isTopCenter then
    win:maximize()
  else
    -- Moving into top-center: remember where the window was so ctrl+down
    -- can put it back.
    helpers.preTopCenterFrames[win:id()] = f
    win:setFrame(centerFrame)
  end
end)

-- "Win+Down": restore a window to its pre-top-center frame, if one was saved.
helpers.restorePreTopCenter = withFocusedWindow(function(win)
  local saved = helpers.preTopCenterFrames[win:id()]
  if saved then
    win:setFrame(saved)
    helpers.preTopCenterFrames[win:id()] = nil
  end
end)

function helpers.toggleDesktop()
  local screen = hs.screen.mainScreen():getUUID()
  local spaces = hs.spaces.allSpaces()[screen]

  if not spaces or #spaces < 2 then
    hs.alert.show("Need at least 2 desktops")
    return
  end

  local currentSpace = hs.spaces.focusedSpace()

  -- If on space 1, press Ctrl+2; if on space 2, press Ctrl+1
  if currentSpace == spaces[1] then
    hs.eventtap.keyStroke({"cmd"}, "2")
  elseif currentSpace == spaces[2] then
    hs.eventtap.keyStroke({"cmd"}, "1")
  else
    -- If on any other space, go to space 1
    hs.eventtap.keyStroke({"cmd"}, "1")
  end
end

-- Close window if multiple windows exist, otherwise quit the app
helpers.quitOrCloseApp = function()
  local win = hs.window.focusedWindow()
  if win then
    local app = win:application()
    local windows = app:allWindows()

    if #windows > 1 then
      win:close()
    else
      app:kill()
    end
  end
end

-- Bind a sequence of keys with timeout
-- Example: helpers.bindSequence({"alt"}, {"M", "E"}, 0.5, function() ... end, function() return true end)
-- condition: optional function that returns true if sequence should be active
function helpers.bindSequence(modifiers, keys, timeout, callback, condition)
  if #keys < 2 then
    error("bindSequence requires at least 2 keys in sequence")
  end

  local modal = nil
  local timer = nil
  local firstKey = keys[1]

  hs.hotkey.bind(modifiers, firstKey, function()
    -- Check condition before activating sequence
    if condition and not condition() then
      -- Pass through the key to the application
      hs.eventtap.keyStroke(modifiers, firstKey, 0)
      return
    end

    -- Cancel existing timer if first key is pressed again
    if timer then
      timer:stop()
      timer = nil
    end

    -- Create modal for subsequent keys
    if not modal then
      modal = hs.hotkey.modal.new()

      -- Bind all subsequent keys in the sequence
      for i = 2, #keys do
        local isLastKey = (i == #keys)
        local key = keys[i]

        modal:bind({}, key, function()
          modal:exit()
          if timer then
            timer:stop()
            timer = nil
          end

          if isLastKey then
            callback()
          end
        end)
      end
    end

    modal:enter()

    -- Set timeout
    timer = hs.timer.doAfter(timeout, function()
      if modal then
        modal:exit()
      end
      timer = nil
    end)
  end)
end

return helpers
