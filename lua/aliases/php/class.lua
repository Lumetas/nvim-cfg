lex = require "lex"
lex.register("cls;", function()
    local filepath = vim.fn.expand("%:p")
    local filename = vim.fn.expand("%:t:r")

    local has_namespace = false

    if filepath ~= "" and vim.fn.filereadable(filepath) == 1 then
        local lines = vim.api.nvim_buf_get_lines(0, 0, 20, false)

        for _, line in ipairs(lines) do
            if line:match("^%s*namespace%s+[%w_\\]+%s*;") then
                has_namespace = true
                break
            end
        end
    end

    local class_name = has_namespace and filename or "%cursor:0%"
    local args_cursor = has_namespace and "%cursor:0%" or "%cursor:1%"
    local return_cursor = has_namespace and "%cursor:1%" or "%cursor:2%"
    local body_cursor = has_namespace and "%cursor:2%" or "%cursor:3%"

    return string.format([[
class %s \{
    public function __construct() \{
        %s
    \}
}
]], class_name, args_cursor, return_cursor, body_cursor)
end, "php")
