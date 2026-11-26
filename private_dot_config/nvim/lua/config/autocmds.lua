-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
-- Add any additional autocmds here

-- Disable autoformat for python files
vim.api.nvim_create_autocmd({ "FileType" }, {
  pattern = { "python" },
  callback = function()
    vim.b.autoformat = false
  end,
})

-- Disable copilot if installed
if vim.fn.exists(":Copilot") == 2 then
  vim.cmd(":Copilot disable")
end

vim.api.nvim_create_autocmd({"BufRead", "BufNewFile"}, {
  pattern = "*",
  callback = function()
    local first_line = vim.fn.getline(1)
    if first_line:match("^#!/.*(bash|sh)") then
      vim.bo.filetype = "sh"
    end
  end,
})

-- Disable autoformat for python files
vim.api.nvim_create_autocmd({ "FileType" }, {
  pattern = { "python" },
  callback = function()
    vim.b.autoformat = false
  end,
})
-- Enable autoformat ONLY for Go files
vim.api.nvim_create_autocmd({ "FileType" }, {
  pattern = { "go" },
  callback = function()
    vim.b.autoformat = true
  end,
})

-- Report saved Neovim sessions to Rex via OSC 7577 for automatic resume.
local osc7577_token = vim.env.OSC7577_TOKEN
vim.env.OSC7577_TOKEN = nil

vim.api.nvim_create_autocmd("SessionWritePost", {
  callback = function()
    if not osc7577_token or vim.v.this_session == "" then return end
    local argv = { "nvim", "-S", vim.v.this_session }
    for i, arg in ipairs(argv) do argv[i] = vim.base64.encode(arg) end
    local body = ("pid=%d:time=%d:argv=%s"):format(
      vim.uv.os_getppid(), os.time(), table.concat(argv, ",")
    )
    local mac = vim.fn.sha256(body .. ":" .. osc7577_token)
    io.stderr:write("\27]7577;", body, ":mac=", mac, "\27\\")
  end,
})
