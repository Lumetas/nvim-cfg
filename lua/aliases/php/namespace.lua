lex = require "lex"
-- =========================================================
-- SMART PHP NAMESPACE: nsp;
-- Composer PSR-4 auto detection
-- =========================================================

local function find_composer(start_dir)
    local dir = vim.fn.fnamemodify(start_dir, ":p")

    while dir and dir ~= "" do
        local file = dir .. "/composer.json"

        if vim.fn.filereadable(file) == 1 then
            return file, dir
        end

        local parent = vim.fn.fnamemodify(dir, ":h")

        if parent == dir then
            break
        end

        dir = parent
    end

    return nil, nil
end

local function normalize_namespace(ns)
    return ns:gsub("\\+$", ""):gsub("^\\+", "")
end


local function detect_namespace()
    local filepath = vim.fn.expand("%:p")

    if filepath == "" then
        return nil
    end

    filepath = vim.fs.normalize(filepath)

    local composer, root = find_composer(
        vim.fn.fnamemodify(filepath, ":h")
    )

    if not composer then
        return nil
    end

    local content = table.concat(vim.fn.readfile(composer), "\n")
    local ok, config = pcall(vim.json.decode, content)

    if not ok or type(config) ~= "table" then
        return nil
    end

    local mappings = {}

    for _, section in ipairs({ "autoload", "autoload-dev" }) do
        local autoload = config[section]

        if type(autoload) == "table"
            and type(autoload["psr-4"]) == "table" then

            for prefix, paths in pairs(autoload["psr-4"]) do
                if type(paths) == "string" then
                    paths = { paths }
                end

                if type(paths) == "table" then
                    for _, path in ipairs(paths) do
                        if type(path) == "string" then
                            table.insert(mappings, {
                                prefix = prefix,
                                path = path,
                            })
                        end
                    end
                end
            end
        end
    end

    -- Сначала проверяем наиболее специфичные mappings
    table.sort(mappings, function(a, b)
        return #a.path > #b.path
    end)

    for _, mapping in ipairs(mappings) do
        local base = vim.fs.normalize(
            root .. "/" .. mapping.path
        ):gsub("/+$", "")

        local relative

        if filepath:sub(1, #base + 1) == base .. "/" then
            relative = filepath:sub(#base + 2)
        else
            goto continue
        end

        -- Убираем имя PHP-файла
        local dirs = relative:match("^(.*)/[^/]+$") or ""

        dirs = dirs:gsub("/", "\\")

        local namespace = mapping.prefix .. dirs

        namespace = namespace:gsub("\\+$", "")

        if namespace ~= "" then
            return namespace
        end

        ::continue::
    end

    return nil
end

lex.register("nsp;", function()
    local namespace = detect_namespace()

    if not namespace then
        namespace = vim.fn.input("Namespace: ")
    end

    if namespace == "" then
        return ""
    end

    return "namespace " .. namespace .. ";\n"
end, "php")
