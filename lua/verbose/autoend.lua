-- Auto-End: pressing Enter on a block-opening line (If/While/For/Function/
-- Sub/Structure/Union/Enum/Match/Select/With/Defer/Test/Operator/
-- Declare Extern) indents the new line and inserts the matching
-- `End <Kind>` closer, with the cursor left at end of line.
--
-- Conservative by design: anchored whole-line patterns, so single-line forms
-- (`If x Then y`, `Defer stmt`), comments, and trailing-comment lines never
-- trigger; a bare `Declare Function x()` line is not a block and is ignored.
local config = require("verbose.config")

local M = {}

-- Classify a raw buffer line -> closer text, or nil when it is not a
-- multi-line block opener.
function M.classify(raw_line)
  local code = raw_line:gsub("^%s+", "")

  -- Statement-level openers (no visibility prefix)
  if code:match("^If%s+.-%sThen%s*$") then return "End If" end
  if code:match("^While%s+.-%s*$") then return "End While" end
  if code:match("^For%s+.-%sTo%s+.-%s*$") then return "End For" end
  if code:match("^Match%s+.-%sWith%s*$") or code:match("^Match%sWith%s*$") then return "End Match" end
  if code:match("^Select%sCase%s+.-%s*$") then return "End Select" end
  if code:match("^With%s+.-%s*$") then return "End With" end
  if code:match("^Defer%s*$") then return "End Defer" end
  if code:match("^Test%s+\".+\"%s*$") then return "End Test" end
  if code:match("^Declare%sExtern%s*$") then return "End Declare" end

  -- Declarations with optional Public/Private/Async prefix
  local c = code:gsub("^(Public)%s+", ""):gsub("^(Private)%s+", ""):gsub("^(Async)%s+", "")
  if c:match("^Structure%s+.-%s*$") then return "End Structure" end
  if c:match("^Union%s+.-%s*$") then return "End Union" end
  if c:match("^Enum%s+.-%s*$") then return "End Enum" end
  if c:match("^Function%s+.-%s*$") then return "End Function" end
  if c:match("^Sub%s+.-%s*$") then return "End Sub" end
  if c:match("^Operator%s+.-%s*$") then return "End Operator" end

  return nil
end

local function indent_unit(bufnr)
  if vim.bo[bufnr].expandtab then
    local sw = vim.bo[bufnr].shiftwidth
    if sw == nil or sw < 1 then sw = 2 end
    return string.rep(" ", sw)
  end
  return "\t"
end

-- Test seam: the headless suite overrides this to simulate insert mode
-- (typeahead is not processed under `nvim -l` script mode).
M._is_insert_mode = function()
  local mode = vim.fn.mode()
  return mode == "i" or mode == "ic" or mode == "R" or mode == "Rc"
end

-- Register the InsertCharPre hook for one buffer. No-op when disabled via
-- config (`auto_end.enabled = false`).
function M.attach(bufnr)
  vim.api.nvim_create_autocmd("InsertCharPre", {
    buffer = bufnr,
    callback = function()
      if vim.v.char ~= "\r" then return end
      local auto = config.options.auto_end
      if not auto or not auto.enabled then return end

      local win = vim.fn.bufwinid(bufnr)
      if win == -1 then return end

      local pos = vim.api.nvim_win_get_cursor(win)
      local row = pos[1] -- 1-based line number of the opener
      local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1]
      if not line then return end

      local closer = M.classify(line)
      if not closer then return end

      -- Only fire when the cursor is at end of the opener line, so pressing
      -- Enter mid-line does not swallow the rest of the line.
      if pos[2] ~= #line then return end

      local indent = line:match("^%s*")
      vim.schedule(function()
        if not vim.api.nvim_buf_is_valid(bufnr) then return end
        if not vim.api.nvim_win_is_valid(win) then return end
        if not M._is_insert_mode() then return end

        -- The line below must still be blank (Tree-sitter may have
        -- pre-indented it; we normalize it below anyway).
        local new_line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1]
        if new_line == nil or new_line:match("%S") then return end

        local text = indent .. indent_unit(bufnr) .. closer
        vim.api.nvim_buf_set_text(bufnr, row, 0, row, #new_line, { text })
        pcall(vim.api.nvim_win_set_cursor, win, { row + 1, #text })
      end)
    end,
  })
end

return M