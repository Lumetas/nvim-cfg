local M = {}

local rules = {}  -- { pattern=, lua_pat=, caps=, template=, ft= }

local function esc(s)
  return (s:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

-- Компиляция: "f {name} {args} :" -> lua_pat + caps
local function compile(pattern)
  local lua_pat, caps = {}, {}
  local i, n = 1, #pattern
  while i <= n do
    local c = pattern:sub(i, i)
    if c == "{" then
      local j = pattern:find("}", i + 1)
      if not j then error("lex: незакрытый { в паттерне: " .. pattern) end
      local name = pattern:sub(i + 1, j - 1)
      table.insert(caps, name)
      table.insert(lua_pat, "(.-)")
      i = j + 1
    else
      local start = i
      while i <= n and pattern:sub(i, i) ~= "{" do i = i + 1 end
      table.insert(lua_pat, esc(pattern:sub(start, i - 1)))
    end
  end
  return table.concat(lua_pat), caps
end

-- Рендер шаблона:
--   {name}          — подставить захват name
--   {args_dollar}   — разбить values.args по пробелам -> "$a, $b, $c"
--   %cursor%        — позиция курсора
--   \{ \}           — литеральные фигурные скобки
--   \n \t           — перенос строки / таб
--   \\              — литеральный обратный слэш
local function render(template, values)
  local out, cursor_pos = {}, nil
  local i, n = 1, #template
  while i <= n do
    local c = template:sub(i, i)

    if template:sub(i, i + 7) == "%cursor%" then
      cursor_pos = #table.concat(out) + 1
      i = i + 8

    elseif c == "\\" then
      local nx = template:sub(i + 1, i + 1)
      if nx == "n" then table.insert(out, "\n"); i = i + 2
      elseif nx == "t" then table.insert(out, "\t"); i = i + 2
      elseif nx == "{" then table.insert(out, "{"); i = i + 2
      elseif nx == "}" then table.insert(out, "}"); i = i + 2
      elseif nx == "\\" then table.insert(out, "\\"); i = i + 2
      else table.insert(out, c); i = i + 1 end

    elseif c == "{" then
      local j = template:find("}", i + 1)
      if not j then error("lex: незакрытый { в шаблоне") end
      local name = template:sub(i + 1, j - 1)
      if name == "args_dollar" then
        local raw = values["args"] or ""
        local parts = {}
        for a in raw:gmatch("%S+") do table.insert(parts, "$" .. a) end
        table.insert(out, table.concat(parts, ", "))
      else
        table.insert(out, values[name] or "")
      end
      i = j + 1

    else
      table.insert(out, c); i = i + 1
    end
  end
  return table.concat(out), cursor_pos
end

--- Регистрирует плоское правило.
function M.register(pattern, template, ft)
  local lua_pat, caps = compile(pattern)
  table.insert(rules, { pattern = pattern, lua_pat = lua_pat, caps = caps, template = template, ft = ft })
end

--- Регистрирует «функции» как отдельные плоские правила.
function M.regFuncs(defs)
  for name, tmpl in pairs(defs) do
    M.register(name .. " ({args})", tmpl)
  end
end

local function try_expand(before, ft)
  for _, r in ipairs(rules) do
    if not r.ft or r.ft == ft then
      -- Ищем ВСЕ совпадения, берём последнее (ближайшее к курсору)
      local last_s, last_e, caps = nil, nil, nil
      local init = 1
      while true do
        local m = { before:find(r.lua_pat, init) }
        if #m == 0 then break end
        last_s, last_e = m[1], m[2]
        caps = {}
        for k = 3, #m do table.insert(caps, m[k]) end
        init = m[1] + 1  -- двигаемся дальше, чтобы найти следующее
      end
      if last_s then
        -- Собираем values
        local values = {}
        for idx, name in ipairs(r.caps) do
          values[name] = caps[idx] or ""
        end
        local rendered, cursor_pos = render(r.template, values)
        -- before = префикс + совпадение; заменяем только совпадение,
        -- префикс сохраняем
        local prefix = before:sub(1, last_s - 1)
        return prefix .. rendered, (cursor_pos and (#prefix + cursor_pos)) or nil, last_e
      end
    end
  end
  return nil
end

function M.expand()
  local ft = vim.bo.filetype
  local line = vim.api.nvim_get_current_line()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))  -- row 1-based, col 0-based
  local before, after = line:sub(1, col), line:sub(col + 1)

  local rendered, cursor_pos = try_expand(before, ft)
  if not rendered then return end

  -- Склеиваем rendered + хвост строки (after) — это то, что должно оказаться в буфере
  local full = rendered .. after

  -- Разбиваем на строки по \n
  local new_lines = {}
  for s in (full .. "\n"):gmatch("(.-)\n") do
    table.insert(new_lines, s)
  end

  -- Определяем, куда ставить курсор
  local target_row, target_col
  if cursor_pos then
    -- cursor_pos — 1-based позиция в rendered
    local up_to = rendered:sub(1, cursor_pos - 1)
    local nl_count = select(2, up_to:gsub("\n", ""))
    target_row = row + nl_count
    -- позиция внутри последней строки (0-based)
    local last_nl = up_to:match(".*()\n") or 0
    target_col = (cursor_pos - 1) - last_nl
  else
    -- курсор в конец rendered
    local nl_count = select(2, rendered:gsub("\n", ""))
    target_row = row + nl_count
    local last_nl = rendered:match(".*()\n") or 0
    target_col = #rendered - last_nl
  end

  -- Заменяем текущую строку на new_lines (многострочно)
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, new_lines)
  vim.api.nvim_win_set_cursor(0, { target_row, target_col })
end

function M.setup(opts)
  opts = opts or {}
  vim.keymap.set("i", opts.keymap or "<C-e>", M.expand, { desc = "lex expand" })
end

function M._debug()
  print("rules: " .. #rules)
  for i, r in ipairs(rules) do
    print(i, "pattern:", r.pattern, "| lua_pat:", r.lua_pat, "| ft:", r.ft or "*")
  end
end

function M._dump()
  for i, r in ipairs(rules) do
    print(i, "pattern=[" .. r.pattern .. "]")
    print("   template=[" .. r.template:gsub("\n", "\\n"):gsub("\t", "\\t") .. "]")
    print("   lua_pat=[" .. r.lua_pat .. "] ft=" .. tostring(r.ft))
  end
end

return M
