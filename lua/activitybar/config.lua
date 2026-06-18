local M = {}

M.defaults = {
	position = "left",
	width = 6,
	item_height = 3,
	auto_open = true,
	mouse = true,
	pinned = true,
	spacing = 1,
	items = {},
	highlights = {
		normal = "ActivityBarNormal",
		active = "ActivityBarActive",
		disabled = "ActivityBarDisabled",
	},
	highlight_definitions = {
		normal = { link = "Normal" },
		active = { bg = "#3a3a3a" },
		disabled = { link = "Comment" },
	},
}

function M.merge(opts)
	return vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
end

function M.normalize_position(position)
	if position == "right" then
		return "right"
	end
	return "left"
end

return M
