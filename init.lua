require("lnpmInstaller")
lnpm = require("lnpm")

require("plugins/custom")(lnpm)
org_path = '~/org/'

require("themes")(lnpm)

require('settings')

-- bubble sort function 
function bubble_sort(list, func)
    for i = 1, #list do
        local done = false
        while not done do
            local index = i - 1
            local value = list[i]
            if func then
                index = index + 1
                value = func(list[index], list[i])
            end
            if value > list[i] then
                list[i] = list[index]
                list[index] = value
                done = true
            else
                done = true
            end
        end
    end
end

require("plugins/nvim-tree")(lnpm)
require("plugins/oil")(lnpm)
require("plugins/cmp")(lnpm)
-- require("complete-hotkeys")

-- require("plugins/lsp")(lnpm)
require("lsp")
require("plugins/telescope")(lnpm)
-- require("plugins/ufo")(lnpm)
require("plugins/hop")(lnpm)
-- require('scratch')
-- require("plugins/startup")(lnpm)
require("plugins/whichkey")(lnpm)

-- lnpm.load('tpope/vim-commentary')


require("plugins/git")(lnpm)

require('plugins/orgmode')(lnpm)
require('plugins/supermaven')(lnpm)

require('plugins/dap')(lnpm)

require('custom')
require('russian')
require('statusline')


require('plugins/lumprojects')(lnpm)
-- require('plugins/lqc')(lnpm)
require('plugins/http')(lnpm)
require('plugins/sql')(lnpm)
-- require('plugins/lsyncer')(lnpm)

require("hotkeys")

-- require("plugins/opencode")(lnpm)
vim.g.neovide_opacity = 0.75

-- vim.cmd('colorscheme leos')

-- lnpm.load_after_install()
-- require("lsyncer").setup()

require('env').setup()


require('plugins/treesitter')(lnpm)
require('session')
require('plugins/conflicts')(lnpm)
require('plugins/gitsigns')(lnpm)
-- require('plugins/hard')(lnpm)
-- require('plugins/neorg')(lnpm)

require('a4f').setup({})


-- require("localAiComplete").setup({
--
--
-- 	fim = false,
--
--     url = "http://localhost:11434/api/generate",
--     model = "qwen2.5-coder:0.5b-base",
--     debounce_ms = 20,
--     max_tokens = 10,
--
--     temperature = 1,
--
--     -- Контекстное окно FIM
--     context_lines_before = 30, -- 30 строк над курсором
--     context_lines_after = 1,  -- 20 строк под курсором
--
--     keymaps = {
--         accept_all = "<C-k>",
--         accept_word = "<C-j>",
--     }
-- })
