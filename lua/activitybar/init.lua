local Split = require("nui.split")
local Config = require("activitybar.config")
local Item = require("activitybar.item")
local Timer = require("activitybar.timer")

local M = {}

local state = {
	config = Config.merge(),
	split = nil,
	ns = vim.api.nvim_create_namespace("activitybar.nvim"),
	line_to_item = {},
	pin_timer = nil,
	refresh_timer = nil,
	pinning = false,
}

local function valid_split()
	return state.split
		and state.split.bufnr
		and vim.api.nvim_buf_is_valid(state.split.bufnr)
		and state.split.winid
		and vim.api.nvim_win_is_valid(state.split.winid)
end

local function is_activitybar_window(winid)
	if not winid or not vim.api.nvim_win_is_valid(winid) then
		return false
	end

	local bufnr = vim.api.nvim_win_get_buf(winid)
	return vim.bo[bufnr].filetype == "activitybar"
end

local function fallback_window()
	for _, winid in ipairs(vim.api.nvim_list_wins()) do
		if not is_activitybar_window(winid) then
			local bufnr = vim.api.nvim_win_get_buf(winid)
			if vim.bo[bufnr].buftype == "" and vim.bo[bufnr].filetype ~= "neo-tree" then
				return winid
			end
		end
	end

	for _, winid in ipairs(vim.api.nvim_list_wins()) do
		if not is_activitybar_window(winid) then
			return winid
		end
	end
end

local function is_at_edge()
	if not valid_split() then
		return false
	end

	local position = vim.api.nvim_win_get_position(state.split.winid)
	local width = vim.api.nvim_win_get_width(state.split.winid)

	if state.config.position == "left" then
		return position[2] == 0
	end

	if state.config.position == "right" then
		return position[2] + width >= vim.o.columns
	end

	return true
end

local function apply_window_options()
	if not valid_split() then
		return
	end

	local winid = state.split.winid
	local width = math.max(state.config.width or Config.defaults.width, 1)

	pcall(vim.api.nvim_win_set_width, winid, width)
	pcall(vim.api.nvim_set_option_value, "colorcolumn", "", { win = winid })
	pcall(vim.api.nvim_set_option_value, "cursorcolumn", false, { win = winid })
	pcall(vim.api.nvim_set_option_value, "cursorline", false, { win = winid })
	pcall(vim.api.nvim_set_option_value, "fillchars", "eob: ", { win = winid })
	pcall(vim.api.nvim_set_option_value, "winfixwidth", true, { win = winid })
end

local function move_to_edge()
	if not valid_split() then
		return false
	end

	local command = state.config.position == "right" and "noautocmd wincmd L" or "noautocmd wincmd H"
	return pcall(vim.api.nvim_win_call, state.split.winid, function()
		vim.cmd(command)
	end)
end

local function is_floating_window(winid)
	local ok, config = pcall(vim.api.nvim_win_get_config, winid)
	return ok and config.relative ~= nil and config.relative ~= ""
end

local function has_floating_window()
	for _, winid in ipairs(vim.api.nvim_list_wins()) do
		if is_floating_window(winid) then
			return true
		end
	end
	return false
end

local function focus_filetype(filetype)
	for _, winid in ipairs(vim.api.nvim_list_wins()) do
		local bufnr = vim.api.nvim_win_get_buf(winid)
		if vim.bo[bufnr].filetype == filetype then
			return pcall(vim.api.nvim_set_current_win, winid)
		end
	end

	return false
end

local function focus_item_target(item)
	if type(item.focus) == "function" then
		return pcall(item.focus, item)
	end

	if type(item.focus_filetype) == "string" and item.focus_filetype ~= "" then
		return focus_filetype(item.focus_filetype)
	end

	return false
end

local function schedule_item_focus(item)
	if type(item) ~= "table" or (type(item.focus) ~= "function" and type(item.focus_filetype) ~= "string") then
		return
	end

	local delay = tonumber(item.focus_delay) or 80
	vim.defer_fn(function()
		focus_item_target(item)
	end, delay)
end

local function set_highlight(bufnr, line, group)
	vim.api.nvim_buf_set_extmark(bufnr, state.ns, line - 1, 0, {
		end_line = line,
		hl_group = group,
		hl_eol = true,
	})
end

local function set_default_highlight(name, definition)
	if definition == false then
		return
	end

	if type(name) ~= "string" or name == "" or type(definition) ~= "table" then
		return
	end

	vim.api.nvim_set_hl(0, name, definition)
end

local function execute_in_target_window(fn)
	local current_win = vim.api.nvim_get_current_win()

	if not is_activitybar_window(current_win) then
		return pcall(fn)
	end

	local target_win = fallback_window()
	if target_win and vim.api.nvim_win_is_valid(target_win) then
		local ok, err = pcall(vim.api.nvim_set_current_win, target_win)
		if not ok then
			return false, err
		end
		return pcall(fn)
	end

	return pcall(fn)
end

local function execute_item(item)
	if not item or not Item.enabled(item) then
		return
	end

	if type(item.callback) == "function" then
		local ok, err = execute_in_target_window(function()
			item.callback(item)
		end)
		if not ok then
			vim.notify(("activitybar.nvim: %s"):format(err), vim.log.levels.ERROR)
		end
		return
	end

	if type(item.command) == "string" and item.command ~= "" then
		local ok, err = execute_in_target_window(function()
			vim.cmd(item.command)
		end)
		if not ok then
			vim.notify(("activitybar.nvim: %s"):format(err), vim.log.levels.ERROR)
		end
	end
end

local function render()
	if not valid_split() then
		return
	end

	local bufnr = state.split.bufnr
	local config = state.config
	local lines = {}
	state.line_to_item = {}

	local item_height = math.max(config.item_height or 1, 1)
	local icon_row = math.ceil(item_height / 2)

	for index, item in ipairs(config.items) do
		if index > 1 then
			for _ = 1, config.spacing do
				lines[#lines + 1] = ""
			end
		end

		for row = 1, item_height do
			local text = row == icon_row and (item.icon or item.label or item.id or "?") or ""
			lines[#lines + 1] = Item.center(text, config.width)
			state.line_to_item[#lines] = item
		end
	end

	vim.bo[bufnr].modifiable = true
	vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
	vim.api.nvim_buf_clear_namespace(bufnr, state.ns, 0, -1)

	for line, item in pairs(state.line_to_item) do
		local group = config.highlights.normal
		if not Item.enabled(item) then
			group = config.highlights.disabled
		elseif Item.active(item) then
			group = config.highlights.active
		end
		set_highlight(bufnr, line, group)
	end

	vim.bo[bufnr].modifiable = false
end

local function set_buffer_keymaps(bufnr)
	local opts = { buffer = bufnr, silent = true, nowait = true }

	vim.keymap.set("n", "<LeftRelease>", function()
		M.execute_at_cursor()
	end, vim.tbl_extend("force", opts, { desc = "Execute activity item" }))

	vim.keymap.set("n", "<CR>", function()
		M.execute_at_cursor()
	end, vim.tbl_extend("force", opts, { desc = "Execute activity item" }))

	vim.keymap.set("n", "r", function()
		M.refresh()
	end, vim.tbl_extend("force", opts, { desc = "Refresh activity bar" }))

	vim.keymap.set("n", "q", function()
		M.close()
	end, vim.tbl_extend("force", opts, { desc = "Close activity bar" }))
end

local function define_highlights()
	local highlights = state.config.highlights
	local definitions = state.config.highlight_definitions

	set_default_highlight(highlights.normal, definitions.normal)
	set_default_highlight(highlights.active, definitions.active)
	set_default_highlight(highlights.disabled, definitions.disabled)
end

local function create_commands()
	vim.api.nvim_create_user_command("ActivityBarOpen", function()
		M.open()
	end, {})
	vim.api.nvim_create_user_command("ActivityBarClose", function()
		M.close()
	end, {})
	vim.api.nvim_create_user_command("ActivityBarToggle", function()
		M.toggle()
	end, {})
	vim.api.nvim_create_user_command("ActivityBarRefresh", function()
		M.refresh()
	end, {})
	vim.api.nvim_create_user_command("ActivityBarPin", function()
		M.pin()
	end, {})
	vim.api.nvim_create_user_command("ActivityBarPosition", function(args)
		M.set_position(args.args)
	end, {
		nargs = "?",
		complete = function()
			return { "left", "right" }
		end,
	})
	vim.api.nvim_create_user_command("ActivityBarTogglePosition", function()
		M.toggle_position()
	end, {})
end

local function create_autocmds()
	local group = vim.api.nvim_create_augroup("ActivityBar", { clear = true })

	vim.api.nvim_create_autocmd("WinNew", {
		group = group,
		callback = function()
			if state.config.pinned then
				M.pin()
				M.schedule_pin()
			end
		end,
	})

	vim.api.nvim_create_autocmd({ "WinClosed", "WinResized", "VimResized" }, {
		group = group,
		callback = function()
			if state.config.pinned then
				M.schedule_pin()
			end
		end,
	})

	vim.api.nvim_create_autocmd({ "BufWinEnter", "BufWinLeave", "WinEnter", "WinLeave", "TabEnter" }, {
		group = group,
		callback = function()
			M.schedule_refresh()
		end,
	})

	vim.api.nvim_create_autocmd("ColorScheme", {
		group = group,
		callback = function()
			define_highlights()
			M.schedule_refresh()
		end,
	})
end

function M.open()
	if valid_split() then
		apply_window_options()
		render()
		return
	end

	if state.config.mouse then
		vim.opt.mouse = "a"
	end

	state.split = Split({
		relative = "editor",
		position = state.config.position,
		size = state.config.width,
		enter = false,
		buf_options = {
			buftype = "nofile",
			bufhidden = "hide",
			filetype = "activitybar",
			modifiable = false,
			swapfile = false,
		},
		win_options = {
			colorcolumn = "",
			cursorcolumn = false,
			cursorline = false,
			foldcolumn = "0",
			fillchars = "eob: ",
			list = false,
			number = false,
			relativenumber = false,
			signcolumn = "no",
			spell = false,
			winfixwidth = true,
			wrap = false,
			winhighlight = table.concat({
				"Normal:ActivityBarNormal",
				"NormalNC:ActivityBarNormal",
				"EndOfBuffer:ActivityBarNormal",
				"CursorColumn:ActivityBarNormal",
				"CursorLine:ActivityBarNormal",
			}, ","),
		},
	})

	state.split:mount()
	apply_window_options()
	set_buffer_keymaps(state.split.bufnr)
	render()
end

function M.close()
	Timer.stop(state, "pin_timer")
	Timer.stop(state, "refresh_timer")

	if state.split then
		pcall(function()
			state.split:unmount()
		end)
		state.split = nil
		state.line_to_item = {}
	end
end

function M.toggle()
	if valid_split() then
		M.close()
	else
		M.open()
	end
end

function M.refresh()
	apply_window_options()
	render()
end

function M.pin()
	apply_window_options()

	if state.pinning or not state.config.pinned or not valid_split() or is_at_edge() or has_floating_window() then
		render()
		return
	end

	state.pinning = true

	local restore_win = vim.api.nvim_get_current_win()
	if is_activitybar_window(restore_win) then
		restore_win = fallback_window()
	end

	move_to_edge()
	apply_window_options()
	render()

	if restore_win and vim.api.nvim_win_is_valid(restore_win) then
		pcall(vim.api.nvim_set_current_win, restore_win)
	end

	state.pinning = false
end

function M.set_position(position)
	state.config.position = Config.normalize_position(position)

	if valid_split() then
		M.pin()
	else
		M.open()
	end
end

function M.toggle_position()
	local position = state.config.position == "left" and "right" or "left"
	M.set_position(position)
end

function M.schedule_pin()
	Timer.schedule(state, "pin_timer", 20, function()
		M.pin()
	end)
end

function M.schedule_refresh()
	Timer.schedule(state, "refresh_timer", 50, function()
		M.refresh()
	end)
end

function M.execute_at_cursor()
	local item = state.line_to_item[vim.fn.line(".")]
	local run_post_action = item and Item.post_action(item)

	execute_item(item)

	if run_post_action then
		M.pin()
	end

	schedule_item_focus(item)

	vim.schedule(function()
		M.refresh()
	end)
end

function M.setup(opts)
	state.config = Config.merge(opts)
	state.config.position = Config.normalize_position(state.config.position)
	define_highlights()
	create_commands()
	create_autocmds()

	if state.config.auto_open then
		vim.schedule(function()
			M.open()
		end)
	end
end

return M
