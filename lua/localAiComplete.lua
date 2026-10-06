local M = {}

local ns_id = vim.api.nvim_create_namespace("simple_ai_completion")
local current_suggestion = ""
local current_handle = nil
local is_inserting = false

local target_row = 0
local target_col = 0
local timer = nil

-- Конфиг по умолчанию
local config = {
    url = "http://localhost:11434/api/generate",
    model = "qwen2.5-coder:0.5b-base",
    debounce_ms = 200,
    max_tokens = 60,          -- -> num_predict
    temperature = 0,
    context_lines = 15,       -- строк ДО курсора
    context_lines_after = 0,  -- строк ПОСЛЕ курсора (0 = как раньше)
    fim = false,              -- включить FIM-режим
    fim_tokens = {
        prefix = "<|fim_prefix|>",
        suffix = "<|fim_suffix|>",
        middle = "<|fim_middle|>",
    },
    -- Жёсткий предохранитель: максимум символов в подсказке
    max_suggestion_chars = 4000,
    hl_group = "Comment",
    keymaps = {
        accept_all = "<C-k>",
        accept_word = "<C-j>",
    }
}

local function clear_suggestion()
    if is_inserting then return end
    vim.api.nvim_buf_clear_namespace(0, ns_id, 0, -1)
    current_suggestion = ""
    target_row = 0
    target_col = 0
    if current_handle then
        pcall(function() current_handle:kill(15) end)
        current_handle = nil
    end
end

local function render_suggestion(row, col, text)
    vim.api.nvim_buf_clear_namespace(0, ns_id, 0, -1)
    if #text == 0 then return end

    local lines = vim.split(text, "\n", { plain = true })
    local first_line = lines[1] or ""
    local virt_lines = {}

    for i = 2, #lines do
        table.insert(virt_lines, { { lines[i], config.hl_group } })
    end

    pcall(vim.api.nvim_buf_set_extmark, 0, ns_id, row - 1, col, {
        virt_text = { { first_line, config.hl_group } },
        virt_text_pos = "inline",
        virt_lines = #virt_lines > 0 and virt_lines or nil
    })
end

-- Собираем prefix (до курсора) и suffix (после курсора)
local function build_context()
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local total_lines = vim.api.nvim_buf_line_count(0)

    -- ---- PREFIX ----
    local start_row = math.max(1, row - config.context_lines)
    local prefix_lines = vim.api.nvim_buf_get_lines(0, start_row - 1, row - 1, false)
    local current_line = vim.api.nvim_get_current_line()
    table.insert(prefix_lines, current_line:sub(1, col))
    local prefix = table.concat(prefix_lines, "\n")

    -- ---- SUFFIX ----
    local suffix = ""
    if config.context_lines_after > 0 then
        local after_end = math.min(total_lines, row + config.context_lines_after)
        local suffix_lines = {}
        -- остаток текущей строки
        table.insert(suffix_lines, current_line:sub(col + 1))
        if after_end > row then
            vim.list_extend(
                suffix_lines,
                vim.api.nvim_buf_get_lines(0, row, after_end, false)
            )
        end
        suffix = table.concat(suffix_lines, "\n")
    end

    return prefix, suffix, row, col
end

local function get_completion()
    if is_inserting then return end
    clear_suggestion()

    local prefix, suffix, row, col = build_context()

    -- Если префикс пустой — не дёргаем модель
    if #prefix:gsub("%s+", "") == 0 then return end

    target_row = row
    target_col = col

    local prompt
    local stop_tokens

    if config.fim then
        prompt = config.fim_tokens.prefix .. prefix
              .. config.fim_tokens.suffix .. suffix
              .. config.fim_tokens.middle
        stop_tokens = {
            "<|endoftext|>",
            "<|fim_pad|>",
            "<|repo_name|>",
            "<|file_sep|>",
            "<|fim_prefix|>",
            "<|fim_suffix|>",
        }
    else
        prompt = prefix
        stop_tokens = { "<|endoftext|>", "<|file_sep|>" }
    end

    local payload = vim.json.encode({
        model = config.model,
        prompt = prompt,
        stream = true,
        raw = config.fim, -- для FIM отключаем шаблонизацию Ollama
        options = {
            temperature = config.temperature,
            num_predict = config.max_tokens,   -- <-- ВОТ ФИКС
            stop = stop_tokens,
        }
    })

    local json_buffer = ""

    current_handle = vim.system(
        { "curl", "-N", "-s", "-X", "POST", "-d", payload, config.url },
        {
            text = true,
            stdout = function(err, data)
                if err or not data or #data == 0 then return end
                json_buffer = json_buffer .. data

                while true do
                    local line, rest = json_buffer:match("^([^\r\n]*)\n(.*)$")
                    if not line then break end
                    json_buffer = rest

                    if #line > 0 then
                        local ok, parsed = pcall(vim.json.decode, line)
                        if ok and parsed and parsed.response then
                            local token = parsed.response:gsub("\r", "")

                            vim.schedule(function()
                                if vim.api.nvim_get_mode().mode ~= "i" or is_inserting then return end

                                -- предохранитель от бесконечного роста
                                if #current_suggestion + #token > config.max_suggestion_chars then
                                    if current_handle then
                                        pcall(function() current_handle:kill(15) end)
                                        current_handle = nil
                                    end
                                    return
                                end

                                current_suggestion = current_suggestion .. token
                                local latest_line = vim.api.nvim_get_current_line()
                                local now_row, now_col = unpack(vim.api.nvim_win_get_cursor(0))

                                if now_row ~= target_row or now_col ~= target_col
                                   or target_col > #latest_line then
                                    return
                                end

                                render_suggestion(target_row, target_col, current_suggestion)
                            end)
                        end
                    end
                end
            end,
        }
    )
end

function M.setup(user_config)
    config = vim.tbl_deep_extend("force", config, user_config or {})
    timer = vim.loop.new_timer()

    vim.api.nvim_create_autocmd({ "InsertCharPre", "TextChangedI" }, {
        callback = function()
            if is_inserting then return end
            clear_suggestion()
            timer:stop()
            timer:start(config.debounce_ms, 0, function()
                vim.schedule(get_completion)
            end)
        end
    })

    vim.api.nvim_create_autocmd("InsertLeave", {
        callback = function()
            is_inserting = false
            clear_suggestion()
        end
    })

    -- [Ctrl + k] — принять всё
    vim.keymap.set("i", config.keymaps.accept_all, function()
        if #current_suggestion > 0 then
            is_inserting = true
            local row, col = unpack(vim.api.nvim_win_get_cursor(0))

            local ins_lines = vim.split(current_suggestion, "\n", { plain = true })

            pcall(vim.api.nvim_buf_set_text, 0, row - 1, col, row - 1, col, ins_lines)

            if #ins_lines > 1 then
                vim.api.nvim_win_set_cursor(0, { row + #ins_lines - 1, #ins_lines[#ins_lines] })
            else
                vim.api.nvim_win_set_cursor(0, { row, col + #current_suggestion })
            end

            is_inserting = false
            clear_suggestion()
        end
    end, { silent = true })

    -- [Ctrl + j] — принять слово/перенос
    vim.keymap.set("i", config.keymaps.accept_word, function()
        if #current_suggestion > 0 then
            local first_word = nil
            local is_newline = false

            if current_suggestion:sub(1, 1) == "\n" then
                first_word = "\n"
                is_newline = true
            else
                first_word = current_suggestion:match("^%s*%S+%s*")
                          or current_suggestion:match("^%s+")
            end

            if first_word then
                is_inserting = true
                local row, col = unpack(vim.api.nvim_win_get_cursor(0))

                if is_newline then
                    local ok = pcall(vim.api.nvim_buf_set_text, 0, row - 1, col, row - 1, col, { "", "" })
                    if ok then
                        vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
                        target_row = row + 1
                        target_col = 0
                    end
                else
                    local ok = pcall(vim.api.nvim_buf_set_text, 0, row - 1, col, row - 1, col, { first_word })
                    if ok then
                        vim.api.nvim_win_set_cursor(0, { row, col + #first_word })
                        target_row = row
                        target_col = col + #first_word
                    end
                end

                current_suggestion = current_suggestion:sub(#first_word + 1)
                render_suggestion(target_row, target_col, current_suggestion)

                vim.defer_fn(function()
                    is_inserting = false
                end, 20)
            end
        end
    end, { silent = true })
end

return M
