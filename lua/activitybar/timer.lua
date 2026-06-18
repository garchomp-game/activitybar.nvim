local M = {}

local function close_timer(timer)
	if not timer then
		return
	end
	pcall(function()
		timer:stop()
	end)
	pcall(function()
		timer:close()
	end)
end

function M.stop(state, key)
	close_timer(state[key])
	state[key] = nil
end

function M.schedule(state, key, delay, callback)
	M.stop(state, key)

	local timer = vim.uv.new_timer()
	state[key] = timer
	timer:start(
		delay,
		0,
		vim.schedule_wrap(function()
			if state[key] == timer then
				state[key] = nil
			end
			close_timer(timer)
			callback()
		end)
	)
end

return M
