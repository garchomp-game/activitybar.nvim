local M = {}

function M.enabled(item)
	if type(item.enabled) == "function" then
		local ok, enabled = pcall(item.enabled, item)
		return ok and enabled ~= false
	end
	return item.enabled ~= false
end

function M.active(item)
	if type(item.active) ~= "function" then
		return false
	end
	local ok, active = pcall(item.active, item)
	return ok and active == true
end

function M.post_action(item)
	return item.post_action ~= false
end

function M.center(text, width)
	text = text or ""
	local text_width = vim.fn.strdisplaywidth(text)
	if text_width >= width then
		return text
	end
	local left = math.floor((width - text_width) / 2)
	local right = width - text_width - left
	return string.rep(" ", left) .. text .. string.rep(" ", right)
end

return M
