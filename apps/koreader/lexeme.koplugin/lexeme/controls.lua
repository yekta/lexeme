-- Sliders, toggles and radio buttons, painted into a View with tap targets.
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local D = require("lexeme/draw")

local C = {}

--[[
A track from x0 to x1 at centre line cy. `value` runs from min to max in steps of `step` (1
unless given); tapping the track or the -/+ buttons calls on_change with the new value, and with
`drag`, so does dragging the knob along it, at each new value it passes.

With `settle` (and an `id` naming the slider in its view) a drag calls on_change once, with the value
where the finger lifts: meanwhile the knob and its label follow the finger (view.slider_preview), for
changes that take a while, such as laying a book out again. `preview_region` is what's redrawn as
the knob moves, when more than the slider's row shows the preview.
]]
function C.slider(view, bb, opts)
    local x0, x1, cy = opts.x0, opts.x1, opts.cy
    local steps = opts.max - opts.min
    local step = opts.step or 1
    local preview = view.slider_preview
    local value = preview and opts.id and preview.id == opts.id and preview.value or opts.value
    local fraction = steps > 0 and (value - opts.min) / steps or 0
    local knob = opts.knob or D.s(46)
    local kx = math.floor(x0 + (x1 - x0) * fraction + 0.5)
    local thick, thin = opts.thick or D.s(6), opts.thin or D.s(2)
    -- `extend` runs the track half a knob past both ends, as the Aa panel's sliders do.
    local pad = opts.extend and math.floor(knob / 2) or 0
    D.rect(bb, x0 - pad, cy - math.floor(thick / 2), kx - x0 + pad, thick)
    D.rect(bb, kx, cy - math.floor(thin / 2), x1 - kx + pad, thin)
    D.icon(bb, "knob", kx - math.floor(knob / 2), cy - math.floor(knob / 2), knob, knob)
    if opts.label then
        D.textCenter(bb, kx, cy - math.floor(knob / 2) - D.s(17), D.face("regular", 29), tostring(value))
    end
    if opts.buttons then
        -- `buttons` may be a table giving the - and + geometry: how far the - starts before the track and
        -- the + after it, their size and their stroke.
        local b = type(opts.buttons) == "table" and opts.buttons or {}
        local size, stroke = b.size or D.s(33), b.stroke or D.s(3)
        local minus_x, plus_x = x0 - (b.minus_at or D.s(107)), x1 + (b.plus_at or D.s(78))
        local bar_y, half = cy - math.floor(stroke / 2), math.floor(size / 2)
        D.rect(bb, minus_x, bar_y, size, stroke)
        D.rect(bb, plus_x, bar_y, size, stroke)
        D.rect(bb, plus_x + math.floor((size - stroke) / 2), bar_y + math.floor(stroke / 2) - half, stroke, size)
        view:pressable(minus_x - D.s(30), cy - D.s(50), D.s(84), D.s(100), function()
            if opts.value > opts.min then opts.on_change(math.max(opts.min, opts.value - step)) end
        end, D.around(minus_x + half, cy, D.s(94), D.s(94)))
        view:pressable(plus_x - D.s(30), cy - D.s(50), D.s(84), D.s(100), function()
            if opts.value < opts.max then opts.on_change(math.min(opts.max, opts.value + step)) end
        end, D.around(plus_x + half, cy, D.s(94), D.s(94)))
    end
    local function valueAt(pos)
        local f = math.max(0, math.min(1, (pos.x - x0) / (x1 - x0)))
        return opts.min + (opts.continuous and f * steps or math.floor(f * steps / step + 0.5) * step)
    end
    view:hit(x0 - D.s(10), cy - D.s(45), x1 - x0 + D.s(20), D.s(90), nil)
    local target = view.hits[#view.hits]
    target.tap = function()
        local pos = view.last_tap
        if not pos then return end
        opts.on_change(valueAt(pos))
    end
    if opts.drag and opts.settle then
        -- The slider's row, label and buttons included, redrawn as the knob moves.
        local reach = opts.buttons and D.s(140) or knob
        local row = opts.preview_region
            or Geom:new{ x = x0 - reach, y = cy - knob - D.s(40), w = x1 - x0 + 2 * reach, h = 2 * knob + D.s(40) }
        local last = opts.value
        view:draggable(x0 - D.s(10), cy - D.s(45), x1 - x0 + D.s(20), D.s(90), function(pos, done)
            local v = valueAt(pos)
            if done then
                view.slider_preview = nil
                if v ~= opts.value then
                    opts.on_change(v)
                else
                    UIManager:setDirty(view, "fast", row)
                end
                return
            end
            if v == last then return end
            last = v
            view.slider_preview = { id = opts.id, value = v }
            UIManager:setDirty(view, "fast", row)
        end)
    elseif opts.drag then
        local last = opts.value
        view:draggable(x0 - D.s(10), cy - D.s(45), x1 - x0 + D.s(20), D.s(90), function(pos)
            local v = valueAt(pos)
            if v ~= last then
                last = v
                opts.on_change(v)
            end
        end)
    end
end

function C.toggle(bb, right, cy, on)
    local w, h = D.s(84), D.s(54)
    D.icon(bb, on and "toggle-on" or "toggle-off", right - w, cy - math.floor(h / 2), w, h)
end

function C.radio(bb, x, cy, on)
    local size = D.s(40)
    D.icon(bb, on and "radio-on" or "radio", x, cy - math.floor(size / 2), size, size)
end

return C
