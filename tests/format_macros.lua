vim.notify = function() end
vim.opt.runtimepath:append(vim.fn.getcwd())

local formatter = require("maud-fmt.formatter")

local function format_lines(lines)
	local bufnr = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
	vim.api.nvim_set_current_buf(bufnr)
	formatter.format()
	return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
end

local function assert_format(name, input, expected)
	local output = format_lines(input)
	if table.concat(output, "\n") ~= table.concat(expected, "\n") then
		error(name .. " failed: format! string braces were altered by the formatter")
	end
end

assert_format(
	"single_line_format",
	{
		"html! {",
		'  a href=(format!("/members/{id}", id)) class="btn" { "link" }',
		'  a href=(format!(r#"/members/{id}"#, id)) class="btn" { "raw" }',
		"}",
	},
	{
		"html! {",
		'  a href=(format!("/members/{id}", id)) class="btn" {',
		'    "link"',
		"  }",
		'  a href=(format!(r#"/members/{id}"#, id)) class="btn" {',
		'    "raw"',
		"  }",
		"}",
	}
)

assert_format(
	"multiline_format",
	{
		"html! {",
		"  a href=(format!(",
		'    "/members/{id}",',
		"    id",
		"  )) class=\"btn\" { \"link\" }",
		"  a href=(format!(",
		'    r#"/members/{id}"#,',
		"    id",
		"  )) class=\"btn\" { \"raw\" }",
		"}",
	},
	{
		"html! {",
		"  a href=(format!(",
		'    "/members/{id}",',
		"    id",
		"  )) class=\"btn\" {",
		'    "link"',
		"  }",
		"  a href=(format!(",
		'    r#"/members/{id}"#,',
		"    id",
		"  )) class=\"btn\" {",
		'    "raw"',
		"  }",
		"}",
	}
)
