
local M = {}

local rules = {}
local universal_rules = {}
local filetype_rules = {}

local rule_cache = {}

local cursor_state = nil
local next_cursor_key = nil

local cursor_augroup = nil

-- =========================================================
-- Utilities
-- =========================================================

local function notify(msg, level)
  vim.notify(
    "[lex] " .. tostring(msg),
    level or vim.log.levels.WARN
  )
end

local function pack(...)
  return {
    n = select("#", ...),
    ...
  }
end

local function is_valid_buffer(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function is_valid_window(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function esc(s)
  return (s:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

-- =========================================================
-- Pattern compilation
-- =========================================================

local function compile(pattern)
  local lua_pat = {}
  local caps = {}

  local i = 1
  local n = #pattern

  while i <= n do
    local c = pattern:sub(i, i)

    if c == "{" then
      local j = pattern:find("}", i + 1, true)

      if not j then
        error("lex: незакрытый { в паттерне: " .. pattern)
      end

      local name = pattern:sub(i + 1, j - 1)

      if name == "" then
        error("lex: пустое имя захвата: " .. pattern)
      end

      caps[#caps + 1] = name
      lua_pat[#lua_pat + 1] = "(.-)"

      i = j + 1
    else
      local start = i

      while i <= n and pattern:sub(i, i) ~= "{" do
        i = i + 1
      end

      lua_pat[#lua_pat + 1] = esc(
        pattern:sub(start, i - 1)
      )
    end
  end

  return table.concat(lua_pat), caps
end

-- =========================================================
-- Rule indexing
-- =========================================================

local function invalidate_cache()
  rule_cache = {}
end

local function build_index(ft)
  local cached = rule_cache[ft]

  if cached then
    return cached
  end

  local applicable = {}

  -- Универсальные правила.
  for _, r in ipairs(universal_rules) do
    applicable[#applicable + 1] = r
  end

  -- Правила конкретного filetype.
  local specific = filetype_rules[ft]

  if specific then
    for _, r in ipairs(specific) do
      applicable[#applicable + 1] = r
    end
  end

  -- Сохраняем исходный порядок регистрации.
  table.sort(applicable, function(a, b)
    return a.order < b.order
  end)

  local by_char = {}
  local wildcard = {}

  for _, r in ipairs(applicable) do
    local first = r.first_char

    if first then
      local bucket = by_char[first]

      if not bucket then
        bucket = {}
        by_char[first] = bucket
      end

      bucket[#bucket + 1] = r
    else
      wildcard[#wildcard + 1] = r
    end
  end

  cached = {
    rules = applicable,
    by_char = by_char,
    wildcard = wildcard,
  }

  rule_cache[ft] = cached

  return cached
end

-- Выбираем только правила, первый символ которых
-- действительно встречается во входной строке.

local function get_candidates(before, index)
  local result = {}
  local seen_rules = {}
  local seen_chars = {}

  local function add_bucket(bucket)
    if not bucket then
      return
    end

    for _, r in ipairs(bucket) do
      if not seen_rules[r] then
        seen_rules[r] = true
        result[#result + 1] = r
      end
    end
  end

  add_bucket(index.wildcard)

  for i = 1, #before do
    local char = before:sub(i, i)

    if not seen_chars[char] then
      seen_chars[char] = true
      add_bucket(index.by_char[char])
    end
  end

  -- Сохраняем приоритет правил.
  table.sort(result, function(a, b)
    return a.order < b.order
  end)

  return result
end

-- =========================================================
-- Rendering
-- =========================================================

local function render(template, values)
  local out = {}
  local cursors = {}

  local i = 1
  local n = #template

  local out_len = 0

  local function append(s)
    out[#out + 1] = s
    out_len = out_len + #s
  end

  while i <= n do
    local c = template:sub(i, i)

    -- Старый формат.
    if template:sub(i, i + 7) == "%cursor%" then
      cursors[0] = out_len + 1
      i = i + 8

    -- Именованный курсор.
    elseif c == "%" then
      local marker, finish = template:sub(i):match(
        "^%%cursor:(%d+)%%()"
      )

      if marker then
        local index = tonumber(marker)

        cursors[index] = out_len + 1
        i = i + finish - 1
      else
        append(c)
        i = i + 1
      end

    -- Экранирование.
    elseif c == "\\" then
      local nx = template:sub(i + 1, i + 1)

      if nx == "n" then
        append("\n")
        i = i + 2

      elseif nx == "t" then
        append("\t")
        i = i + 2

      elseif nx == "{" then
        append("{")
        i = i + 2

      elseif nx == "}" then
        append("}")
        i = i + 2

      elseif nx == "\\" then
        append("\\")
        i = i + 2

      else
        append(c)
        i = i + 1
      end

    -- Подстановка.
    elseif c == "{" then
      local j = template:find("}", i + 1, true)

      if not j then
        error("lex: незакрытый { в шаблоне")
      end

      local name = template:sub(i + 1, j - 1)

      if name == "args_dollar" then
        local raw = values.args or ""
        local parts = {}

        for arg in raw:gmatch("%S+") do
          parts[#parts + 1] = "$" .. arg
        end

        append(table.concat(parts, ", "))
      else
        append(values[name] or "")
      end

      i = j + 1

    else
      append(c)
      i = i + 1
    end
  end

  return table.concat(out), cursors
end

-- =========================================================
-- Registration
-- =========================================================

function M.register(pattern, template, ft)
  assert(
    type(pattern) == "string" and #pattern > 0,
    "lex: pattern должен быть непустой строкой"
  )

  assert(
    type(template) == "string"
      or type(template) == "function",
    "lex: template должен быть строкой или функцией"
  )

  assert(
    ft == nil or type(ft) == "string",
    "lex: ft должен быть строкой или nil"
  )

  local lua_pat, caps = compile(pattern)

  local first = pattern:sub(1, 1)

  if first == "{" then
    first = nil
  end

  local r = {
    pattern = pattern,
    lua_pat = lua_pat,
    caps = caps,
    template = template,
    ft = ft,
    first_char = first,
    order = #rules + 1,
  }

  rules[#rules + 1] = r

  if ft then
    local bucket = filetype_rules[ft]

    if not bucket then
      bucket = {}
      filetype_rules[ft] = bucket
    end

    bucket[#bucket + 1] = r
  else
    universal_rules[#universal_rules + 1] = r
  end

  invalidate_cache()
end

function M.regFuncs(defs)
  for name, tmpl in pairs(defs) do
    M.register(name .. " ({args})", tmpl)
  end
end

-- =========================================================
-- Cursor management
-- =========================================================

local function clear_cursor_state()
  local state = cursor_state

  if not state then
    return
  end

  cursor_state = nil

  if state.keymap_installed and is_valid_buffer(state.buf) then
    pcall(
      vim.keymap.del,
      "i",
      state.key,
      {
        buffer = state.buf,
      }
    )
  end
end

local function set_cursor(pos, state)
  if not pos then
    return false
  end

  if not is_valid_buffer(state.buf) then
    clear_cursor_state()
    return false
  end

  if not is_valid_window(state.win) then
    clear_cursor_state()
    return false
  end

  if vim.api.nvim_win_get_buf(state.win) ~= state.buf then
    clear_cursor_state()
    return false
  end

  local before = state.rendered:sub(1, pos - 1)

  local nl_count = select(
    2,
    before:gsub("\n", "")
  )

  local last_nl = before:match(".*()\n") or 0

  local target_row = state.row + nl_count
  local target_col = #before - last_nl

  local line_count = vim.api.nvim_buf_line_count(state.buf)

  if target_row < 1 or target_row > line_count then
    return false
  end

  local line = vim.api.nvim_buf_get_lines(
    state.buf,
    target_row - 1,
    target_row,
    false
  )[1]

  if not line then
    return false
  end

  target_col = math.min(target_col, #line)

  local ok = pcall(
    vim.api.nvim_win_set_cursor,
    state.win,
    {
      target_row,
      target_col,
    }
  )

  return ok
end

local function next_cursor()
  local state = cursor_state

  if not state then
    return false
  end

  local next_position = state.position + 1
  local next_index = state.indices[next_position]

  if next_index == nil then
    clear_cursor_state()
    return false
  end

  state.position = next_position

  return set_cursor(
    state.cursors[next_index],
    state
  )
end

local function install_cursor_mapping(state)
  local key = next_cursor_key

  if not key then
    return
  end

  state.key = key

  local ok, err = pcall(
    vim.keymap.set,
    "i",
    key,
    function()
      local current = cursor_state

      if current and current.buf == state.buf then
        local next_position = current.position + 1

        if current.indices[next_position] ~= nil then
          current.position = next_position

          set_cursor(
            current.cursors[current.indices[next_position]],
            current
          )

          return
        end
      end

      clear_cursor_state()

      -- Возвращаем обычное поведение клавиши.
      local keys = vim.api.nvim_replace_termcodes(
        key,
        true,
        false,
        true
      )

      vim.api.nvim_feedkeys(keys, "n", false)
    end,
    {
      buffer = state.buf,
      desc = "lex next cursor",
    }
  )

  if ok then
    state.keymap_installed = true
  else
    notify("не удалось установить cursor mapping: " .. tostring(err))
  end
end

-- =========================================================
-- Matching
-- =========================================================

local function find_last_match(text, pattern)
  local last_start
  local last_end
  local last_match

  local init = 1
  local text_len = #text

  while init <= text_len + 1 do
    local match = pack(text:find(pattern, init))

    local s = match[1]
    local e = match[2]

    if not s then
      break
    end

    last_start = s
    last_end = e
    last_match = match

    -- Разрешаем перекрывающиеся совпадения.
    -- Защита от бесконечного цикла на пустых совпадениях.
    init = s + 1
  end

  return last_start, last_end, last_match
end

local function try_expand(before, ft)
  local index = build_index(ft)
  local candidates = get_candidates(before, index)

  for _, r in ipairs(candidates) do
    local last_s, last_e, match = find_last_match(
      before,
      r.lua_pat
    )

    if last_s then
      local values = {}

      -- Поддерживается любое количество захватов.
      for i, name in ipairs(r.caps) do
        values[name] = match[i + 2] or ""
      end

      local template = r.template

      if type(template) == "function" then
        template = template(values)

        if type(template) ~= "string" then
          error("lex: callback должен возвращать строку")
        end
      end

      local rendered, cursors = render(
        template,
        values
      )

      local prefix = before:sub(1, last_s - 1)
      local prefix_len = #prefix

      for idx, pos in pairs(cursors) do
        cursors[idx] = prefix_len + pos
      end

      return prefix .. rendered, cursors
    end
  end

  return nil
end

-- =========================================================
-- Expansion
-- =========================================================

function M.expand()
  clear_cursor_state()

  local buf = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()

  if not is_valid_buffer(buf) or not is_valid_window(win) then
    return
  end

  if not vim.bo[buf].modifiable then
    return
  end

  local ft = vim.bo[buf].filetype
  local line = vim.api.nvim_get_current_line()

  local row, col = unpack(
    vim.api.nvim_win_get_cursor(win)
  )

  local before = line:sub(1, col)
  local after = line:sub(col + 1)

  -- Защищаем обработку callback и рендеринг.
  local ok, rendered, cursors = pcall(
    try_expand,
    before,
    ft
  )

  if not ok then
    notify(rendered)
    return
  end

  if not rendered then
    return
  end

  local full = rendered .. after

  -- Разбиение на строки без gmatch.
  local new_lines = {}
  local start = 1

  while true do
    local nl = full:find("\n", start, true)

    if not nl then
      new_lines[#new_lines + 1] = full:sub(start)
      break
    end

    new_lines[#new_lines + 1] = full:sub(start, nl - 1)

    start = nl + 1
  end

  -- Запись результата.
  local write_ok, write_err = pcall(
    vim.api.nvim_buf_set_lines,
    buf,
    row - 1,
    row,
    false,
    new_lines
  )

  if not write_ok then
    notify("ошибка изменения буфера: " .. tostring(write_err))
    return
  end

  -- Собираем индексы курсоров.
  local indices = {}

  for index in pairs(cursors) do
    if type(index) == "number" then
      indices[#indices + 1] = index
    end
  end

  table.sort(indices)

  if #indices > 0 then
    local state = {
      rendered = rendered,
      cursors = cursors,
      indices = indices,
      position = 1,
      row = row,
      buf = buf,
      win = win,
      key = nil,
      keymap_installed = false,
    }

    cursor_state = state

    -- Первый курсор.
    set_cursor(
      cursors[indices[1]],
      state
    )

    -- Последовательность нужна только при наличии
    -- нескольких различных позиций.
    if #indices > 1 then
      install_cursor_mapping(state)
    end

  else
    -- Курсора нет: перемещаемся в конец вставки.
    local nl_count = select(
      2,
      rendered:gsub("\n", "")
    )

    local last_nl = rendered:match(".*()\n") or 0

    pcall(
      vim.api.nvim_win_set_cursor,
      win,
      {
        row + nl_count,
        #rendered - last_nl,
      }
    )
  end
end

-- =========================================================
-- Setup
-- =========================================================

function M.setup(opts)
  opts = opts or {}

  clear_cursor_state()

  next_cursor_key = opts.next_cursor_key

  vim.keymap.set(
    "i",
    opts.keymap or "<C-e>",
    M.expand,
    {
      desc = "lex expand",
    }
  )

  -- Автоматическая очистка временных mapping.
  if not cursor_augroup then
    cursor_augroup = vim.api.nvim_create_augroup(
      "LexCursorState",
      {
        clear = true,
      }
    )

    vim.api.nvim_create_autocmd(
      {
        "InsertLeave",
        "BufLeave",
        "BufWipeout",
      },
      {
        group = cursor_augroup,
        callback = function()
          clear_cursor_state()
        end,
      }
    )
  end
end

-- =========================================================
-- Debug
-- =========================================================

function M._debug()
  print("rules: " .. #rules)
  print("universal: " .. #universal_rules)

  for ft, list in pairs(filetype_rules) do
    print("filetype:", ft, "rules:", #list)
  end

  for i, r in ipairs(rules) do
    print(
      i,
      "pattern:",
      r.pattern,
      "| lua_pat:",
      r.lua_pat,
      "| ft:",
      r.ft or "*",
      "| first:",
      r.first_char or "*",
      "| type:",
      type(r.template)
    )
  end
end

function M._dump()
  for i, r in ipairs(rules) do
    print(i, "pattern=[" .. r.pattern .. "]")

    if type(r.template) == "string" then
      print(
        "   template=[" ..
        r.template:gsub("\n", "\\n"):gsub("\t", "\\t") ..
        "]"
      )
    else
      print("   template=[callback]")
    end

    print(
      "   lua_pat=[" .. r.lua_pat ..
      "] ft=" .. tostring(r.ft) ..
      " first=" .. tostring(r.first_char)
    )
  end
end

-- =========================================================
-- Public API
-- =========================================================

return M
