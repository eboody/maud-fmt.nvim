local M = {}

-- Store configuration
local config = {
	indent_size = 2,
}

local function protect_format_strings(text, placeholder_open, placeholder_close)
	local out = {}
	local i = 1
	local text_len = #text

	while i <= text_len do
		local s, e = text:find("format!%s*%(", i)
		if not s then
			table.insert(out, text:sub(i))
			break
		end

		table.insert(out, text:sub(i, e))
		i = e + 1

		local j = i
		while j <= text_len and text:sub(j, j):match("%s") do
			j = j + 1
		end

		table.insert(out, text:sub(i, j - 1))
		i = j

		if i > text_len then
			break
		end

		local ch = text:sub(i, i)
		if ch == '"' then
			local k = i + 1
			local escaped = false
			while k <= text_len do
				local c = text:sub(k, k)
				if escaped then
					escaped = false
				elseif c == "\\" then
					escaped = true
				elseif c == '"' then
					break
				end
				k = k + 1
			end

			if k <= text_len then
				local str = text:sub(i, k)
				local protected = str:gsub("{", placeholder_open):gsub("}", placeholder_close)
				table.insert(out, protected)
				i = k + 1
			else
				table.insert(out, text:sub(i))
				break
			end
		elseif ch == "r" then
			local hash_pos = i + 1
			local hash_count = 0
			while hash_pos <= text_len and text:sub(hash_pos, hash_pos) == "#" do
				hash_count = hash_count + 1
				hash_pos = hash_pos + 1
			end

			if hash_pos <= text_len and text:sub(hash_pos, hash_pos) == '"' then
				local closing = '"' .. string.rep("#", hash_count)
				local close_pos = text:find(closing, hash_pos + 1, true)
				if close_pos then
					local end_pos = close_pos + #closing - 1
					local str = text:sub(i, end_pos)
					local protected = str:gsub("{", placeholder_open):gsub("}", placeholder_close)
					table.insert(out, protected)
					i = end_pos + 1
				else
					table.insert(out, text:sub(i))
					break
				end
			end
		end
	end

	return table.concat(out)
end

local function scan_format_state(line, state)
	local line_len = #line

	local function scan_from(start_idx)
		local i = start_idx
		while i <= line_len do
			local ch = line:sub(i, i)
			if state.in_string then
				if state.escaped then
					state.escaped = false
					i = i + 1
				elseif ch == "\\" then
					state.escaped = true
					i = i + 1
				elseif ch == '"' then
					state.in_string = false
					i = i + 1
				else
					i = i + 1
				end
			elseif state.in_raw then
				local delim = state.raw_delim
				if delim and line:sub(i, i + #delim - 1) == delim then
					state.in_raw = false
					state.raw_delim = nil
					i = i + #delim
				else
					i = i + 1
				end
			else
				if ch == '"' then
					state.in_string = true
					i = i + 1
				elseif ch == "r" then
					local hash_pos = i + 1
					local hash_count = 0
					while hash_pos <= line_len and line:sub(hash_pos, hash_pos) == "#" do
						hash_count = hash_count + 1
						hash_pos = hash_pos + 1
					end
					if hash_pos <= line_len and line:sub(hash_pos, hash_pos) == '"' then
						state.in_raw = true
						state.raw_delim = '"' .. string.rep("#", hash_count)
						i = hash_pos + 1
					else
						i = i + 1
					end
				elseif ch == "(" then
					state.paren_depth = state.paren_depth + 1
					i = i + 1
				elseif ch == ")" then
					state.paren_depth = state.paren_depth - 1
					i = i + 1
					if state.paren_depth <= 0 then
						state.in_format = false
						state.paren_depth = 0
						state.in_string = false
						state.escaped = false
						state.in_raw = false
						state.raw_delim = nil
						return
					end
				else
					i = i + 1
				end
			end
		end
	end

	if state.in_format then
		scan_from(1)
	else
		local start = line:find("format!%s*%(")
		if start then
			local paren_start = line:find("%(", start)
			if paren_start then
				state.in_format = true
				state.paren_depth = 0
				state.in_string = false
				state.escaped = false
				state.in_raw = false
				state.raw_delim = nil
				scan_from(paren_start)
			end
		end
	end

	return state
end

-- Format the current buffer's Maud HTML templates

local function format_block(bufnr, content, start_line, end_line)
	if not start_line or not end_line then
		vim.notify("No complete html! block found", vim.log.levels.WARN)
		return
	end

	-- Extract the html block
	local html_block = {}
	for i = start_line, end_line do
		table.insert(html_block, content[i])
	end

	-- Get the base indentation from the first line
	local base_indent = html_block[1]:match("^%s*")

	-- Join with consistent line endings
	local original_text = table.concat(html_block, "\n")

	-- Fix the problem with link tags on one line
	local placeholder_open = "<<<MAUD_FMT_OPEN>>>"
	local placeholder_close = "<<<MAUD_FMT_CLOSE>>>"
	local processed_text = protect_format_strings(original_text, placeholder_open, placeholder_close)
		-- Add newlines after opening braces
		:gsub("{([^}])", "{\n%1")
		-- Add newlines before closing braces
		:gsub("([^{])}", "%1\n}")
		-- Don't break empty braces
		:gsub("{}([^\n])", "{}\n")
		-- Split HTML tags with attributes that are on the same line
		:gsub(
			"(%s*)link%s+([^{}]+)%s*{}",
			"\n%1link %2{}"
		)
		-- Restore protected braces inside format! strings
		:gsub(placeholder_open, "{")
		:gsub(placeholder_close, "}")

	-- Split into lines
	local lines = {}
	for line in processed_text:gmatch("([^\n]*)\n?") do
		if line ~= "" then
			table.insert(lines, line)
		end
	end

	-- Format with proper indentation
	local result = {}
	local indent_size = config.indent_size

	-- Keep the first line as-is
	table.insert(result, lines[1])

	-- Process middle lines
	local indent_level = 1
	local in_match = false
	local in_arm = false
	local format_state = {
		in_format = false,
		paren_depth = 0,
		in_string = false,
		escaped = false,
		in_raw = false,
		raw_delim = nil,
	}

	for i = 2, #lines - 1 do
		local line = lines[i]
		local was_in_format = format_state.in_format
		format_state = scan_format_state(line, {
			in_format = format_state.in_format,
			paren_depth = format_state.paren_depth,
			in_string = format_state.in_string,
			escaped = format_state.escaped,
			in_raw = format_state.in_raw,
			raw_delim = format_state.raw_delim,
		})
		local is_arg_line = was_in_format and format_state.in_format

		if is_arg_line then
			table.insert(result, line)
			goto continue
		end
		local trimmed = line:gsub("^%s*", ""):gsub("%s*$", "")

		-- Skip empty lines
		if trimmed == "" then
			goto continue
		end

		-- Handle special syntax
		if trimmed:match("^@match") then
			in_match = true
		elseif in_match and trimmed:match("=>") then
			in_arm = true
		elseif in_arm and trimmed == "," then
			in_arm = false
		end

		-- Adjust indent for closing braces
		if trimmed:match("^}") then
			indent_level = math.max(0, indent_level - 1)
			-- Check if this is the end of a match block
			if in_match and indent_level == 0 then
				in_match = false
				in_arm = false
			end
		end

		table.insert(result, base_indent .. string.rep(" ", indent_size * indent_level) .. trimmed)

		-- Update indent level for the next line
		if trimmed:match("{%s*$") and not trimmed:match("{}%s*$") then
			indent_level = indent_level + 1
		end

		::continue::
	end

	-- Make sure the last line (closing brace) is properly indented
	if #lines > 0 then
		local last_line = lines[#lines]
		local trimmed_last = last_line:gsub("^%s*", ""):gsub("%s*$", "")
		-- If it's just a closing brace, indent it to match the opening html! { line
		if trimmed_last:match("}") then
			table.insert(result, base_indent .. trimmed_last)
		else
			table.insert(result, last_line) -- Keep complex last lines as-is
		end
	end

	-- Replace the original html block with the formatted version
	vim.api.nvim_buf_set_lines(bufnr, start_line - 1, end_line, false, result)
	vim.notify("Maud HTML formatted", vim.log.levels.INFO)
end

function M.format()
  local bufnr = vim.api.nvim_get_current_buf()
  local content = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  local found_blocks = {}
  local current_start_line = nil
  local in_html = false
  local brace_count = 0

  for i, line in ipairs(content) do
    if not in_html and line:match("html!%s*{") then
      current_start_line = i
      in_html = true
      brace_count = 1
    elseif in_html then
      for char in line:gmatch(".") do
        if char == "{" then
          brace_count = brace_count + 1
        elseif char == "}" then
          brace_count = brace_count - 1
        end
      end

      if brace_count == 0 then
        table.insert(found_blocks, {
            start_line = current_start_line,
            end_line = i
        })
        current_start_line = nil
        in_html = false
        brace_count = 0
      end
    end
  end

  -- Sort in reverse order of end_line to handle modifications correctly
  table.sort(found_blocks, function(a, b)
      return a.end_line > b.end_line
  end)
  for _, block in ipairs(found_blocks) do
    format_block(bufnr, content, block.start_line, block.end_line)
  end
  vim.notify("All Maud HTML blocks formatted", vim.log.levels.INFO)
end
-- Initialize the formatter with configuration
function M.setup(user_config)
	config = vim.tbl_deep_extend("force", config, user_config or {})
end

return M
