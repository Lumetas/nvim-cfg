-- Кастомизируемый статусбар для Neovim.
-- Умеет секции (left / fill / right), компоненты и подсветку из темы leos.nvim
-- (включая новогоднюю анимацию LeosXmas1..N, если включён enableXmas).
--
-- Пример кастомизации:
--   require("statusline").setup({
--     icons = { git = " " },
--     sections = {
--       left = {
--         { parts = { "file", "modified", "readonly" }, hl = "main", xmas = 1 },
--         { parts = { "separator", "git" }, hl = "main", xmas = 2 },
--       },
--       fill = { hl = "main", xmas = 3 },
--       right = {
--         { parts = { "filetype", "space", "fileformat", "separator_left", "column" }, hl = "main", xmas = 4 },
--         { parts = { "space" }, hl = "tail", xmas = 5 },
--       },
--     },
--     components = {
--       my_component = function(ctx) return ctx.mode end,
--     },
--   })

local M = {}

local defaults = {
  laststatus = 3, -- Важно! Без этого будет работать некорректно.

  icons = {
    git = " ",
    separator_right = "  ",
    separator_left = "  ",
    file = "  ",
    unix = " ",
    dos = " ",
    modified = "",
    readonly = "",
  },

  -- Имена highlight-групп по умолчанию
  highlights = {
    main = "StatusLine",
    tail = "StatusLineNC",
  },

  -- Новогодняя анимация: если в теме включён enableXmas, сегменты будут
  -- использовать анимированные группы LeosXmas1..N со сдвигом фазы.
  xmas = {
    enabled = true,
    groups = { "LeosXmas1", "LeosXmas2", "LeosXmas3", "LeosXmas4", "LeosXmas5" },
  },

  git = {
    enabled = true,
    cache = true, -- кэшировать ветку между событиями (обновляется на BufEnter/BufWritePost)
  },

  -- Секции статусбара. Сегмент: { parts = { "имя_компонента", ... }, hl = "main", xmas = 1 }
  -- fill — это %= (заполняет пространство между left и right).
  sections = {
    left = {
      { parts = { "file", "modified", "readonly" }, hl = "main", xmas = 1 },
      { parts = { "separator", "git" }, hl = "main", xmas = 2 },
    },
    fill = { hl = "main", xmas = 3 },
    right = {
      { parts = { "filetype", "space", "fileformat", "separator_left", "column" }, hl = "main", xmas = 4 },
      { parts = { "space" }, hl = "tail", xmas = 5 },
    },
  },

  events = {
    "BufEnter",
    "BufWritePost",
    "FileChangedShellPost",
    "TextChanged",
    "TextChangedI",
    "VimResized",
  },

  components = {
    file = function(ctx)
      return ctx.icons.file .. "%f"
    end,
    modified = function(ctx)
      return ctx.bo.modified and (" " .. ctx.icons.modified) or ""
    end,
    readonly = function(ctx)
      return ctx.bo.readonly and (" " .. ctx.icons.readonly) or ""
    end,
    separator = function(ctx)
      return ctx.icons.separator_right
    end,
    git = function(ctx)
      local branch = ctx.git_branch()
      return branch ~= "" and (ctx.icons.git .. branch) or ""
    end,
    filetype = function(ctx)
      return ctx.bo.filetype ~= "" and ctx.bo.filetype or "no ft"
    end,
    space = function()
      return " "
    end,
    fileformat = function(ctx)
      return ctx.bo.fileformat == "unix" and ctx.icons.unix or ctx.icons.dos
    end,
    separator_left = function(ctx)
      return ctx.icons.separator_left
    end,
    column = function()
      return "%c"
    end,
  },
}

M.config = nil
local augroup_id = nil
local git_cache = { cwd = nil, branch = "" }

local function get_git_branch(cfg, force)
  if not cfg.git.enabled then
    return ""
  end

  local cwd = vim.fn.getcwd()
  if cfg.git.cache and not force and git_cache.cwd == cwd then
    return git_cache.branch
  end

  local handle = io.popen("git branch --show-current 2>/dev/null | tr -d '\n'")
  local branch = ""
  if handle then
    branch = handle:read("*a") or ""
    handle:close()
  end

  git_cache.cwd = cwd
  git_cache.branch = branch
  return branch
end

-- Активна ли новогодняя анимация (тема leos + enableXmas + группы созданы)
local function xmas_active(cfg)
  if not cfg.xmas.enabled then
    return false
  end
  if vim.g.colors_name ~= "leos" then
    return false
  end
  local ok, leos = pcall(require, "leos")
  if not (ok and leos.config and leos.config.enableXmas) then
    return false
  end
  local first = cfg.xmas.groups[1]
  return first ~= nil and vim.fn.hlexists(first) == 1
end

local function resolve_hl(cfg, segment, use_xmas)
  local hl = segment.hl or "main"
  if use_xmas and segment.xmas and cfg.xmas.groups[segment.xmas] then
    return cfg.xmas.groups[segment.xmas]
  end
  if type(hl) == "string" and cfg.highlights[hl] then
    return cfg.highlights[hl]
  end
  return hl
end

local function segment_parts(segment)
  if type(segment) == "string" or type(segment) == "function" then
    return { segment }
  end
  return segment.parts or {}
end

--- Собрать строку статусбара.
--- @param event string? имя события, по которому происходит обновление
--- @return string
function M.build(event)
  local cfg = M.config
  local use_xmas = xmas_active(cfg)

  local refresh_git = event == nil
    or event == "BufEnter"
    or event == "BufWritePost"
    or event == "FileChangedShellPost"
    or event == "ColorScheme"

  local ctx = {
    config = cfg,
    icons = cfg.icons,
    bo = vim.bo,
    wo = vim.wo,
    event = event,
    mode = vim.api.nvim_get_mode().mode,
    git_branch = function()
      return get_git_branch(cfg, refresh_git)
    end,
  }

  local out = {}
  local current_hl = nil
  local function set_hl(hl)
    if hl ~= current_hl then
      table.insert(out, "%#" .. hl .. "#")
      current_hl = hl
    end
  end

  local function emit(segments)
    for _, segment in ipairs(segments or {}) do
      local seg_tbl = type(segment) == "table" and segment or {}
      set_hl(resolve_hl(cfg, seg_tbl, use_xmas))

      for _, part in ipairs(segment_parts(segment)) do
        local comp = part
        if type(part) == "string" then
          comp = cfg.components[part]
        end

        if type(comp) == "function" then
          local text = comp(ctx)
          if text then
            table.insert(out, text)
          end
        elseif type(comp) == "string" then
          table.insert(out, comp)
        end
      end
    end
  end

  emit(cfg.sections.left)

  -- Заполнитель: подсветка, активная перед %=, красит пустое пространство
  local fill = cfg.sections.fill
  if fill then
    set_hl(resolve_hl(cfg, type(fill) == "table" and fill or {}, use_xmas))
  end
  table.insert(out, "%=")

  emit(cfg.sections.right)

  return table.concat(out)
end

--- Обновить статусбар (пересобрать строку и записать в vim.o.statusline).
--- @param event string?
--- @return string
function M.refresh(event)
  local line = M.build(event)
  vim.o.statusline = line
  return line
end

local function attach_autocmds(cfg)
  local group = vim.api.nvim_create_augroup("LeosStatusline", { clear = true })
  augroup_id = group

  vim.api.nvim_create_autocmd(cfg.events, {
    group = group,
    pattern = "*",
    callback = function(ev)
      M.refresh(ev.event)
    end,
  })

  -- При смене цветовой схемы/темы пересобираем строку:
  -- активные highlight-группы могли измениться (StatusLine <-> LeosXmasN).
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      M.refresh("ColorScheme")
    end,
  })
end

--- Зарегистрировать пользовательский компонент.
--- @param name string
--- @param fn fun(ctx: table): string?
function M.register_component(name, fn)
  M.config.components[name] = fn
end

--- Настройка модуля. При require("statusline") вызывается автоматически с дефолтами.
--- @param opts table?
function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})

  vim.opt.laststatus = M.config.laststatus
  git_cache = { cwd = nil, branch = "" }

  if augroup_id and vim.api.nvim_del_augroup_by_id then
    pcall(vim.api.nvim_del_augroup_by_id, augroup_id)
  end
  attach_autocmds(M.config)

  M.refresh()
  return M
end


return M
