local root = vim.fn.getcwd()
vim.opt.runtimepath:append(root)
package.path = root .. '/scripts/?.lua;' .. package.path

-- The cache tests compile into, clear and delete from stdpath('cache')/token.
-- `make test` points XDG_CACHE_HOME at a temporary directory and sets
-- TOKEN_ISOLATED_CACHE.
if not vim.env.TOKEN_ISOLATED_CACHE then
  error('run `make test`: the cache tests need its temporary XDG_CACHE_HOME', 0)
end

local token = require('token')

local function equal(actual, expected, message)
  if not vim.deep_equal(actual, expected) then
    error((message or 'values differ') .. ': expected ' .. vim.inspect(expected) .. ', got ' .. vim.inspect(actual), 0)
  end
end

local function truthy(value, message)
  if not value then
    error(message or 'expected truthy value', 0)
  end
end

local function fails(pattern, callback)
  local ok, err = pcall(callback)
  if ok or not tostring(err):match(pattern) then
    error('expected error matching ' .. pattern .. ', got ' .. tostring(err), 0)
  end
end

local function hl(name)
  return vim.api.nvim_get_hl(0, { name = name, link = false })
end

local function load_theme(background, colorscheme)
  vim.o.background = background or 'dark'
  token.load(colorscheme)
end

local function loaded(plugin)
  return package.loaded['token.groups.plugins.' .. plugin] ~= nil
end

local function read_text(path)
  local file = assert(io.open(root .. '/' .. path, 'rb'))
  local content = assert(file:read('*a'))
  assert(file:close())
  return content
end

local function sorted_keys(value)
  local keys = vim.tbl_keys(value)
  table.sort(keys)
  return keys
end

-- Public callback and Emacs installation inventories follow the appearance registry.
local appearances = require('token.appearance').all()
local config_source = read_text('lua/token/config.lua')
for _, alias in ipairs({ 'OnColors', 'OnHighlights' }) do
  local declaration = config_source:match('%-%-%-@alias token%.' .. alias .. ' [^\n]+')
  truthy(declaration, 'missing token.' .. alias .. ' annotation')
  for _, appearance in ipairs(appearances) do
    truthy(declaration:find("'" .. appearance.name .. "'", 1, true), 'token.' .. alias .. ' omits ' .. appearance.name)
  end
end

local emacs_readme = read_text('contrib/emacs/README.md')
local emacs_suffixes = {}
local ansi_slots = {
  'black',
  'red',
  'green',
  'yellow',
  'blue',
  'magenta',
  'cyan',
  'white',
  'bright-black',
  'bright-red',
  'bright-green',
  'bright-yellow',
  'bright-blue',
  'bright-magenta',
  'bright-cyan',
  'bright-white',
}
for _, appearance in ipairs(appearances) do
  emacs_suffixes[#emacs_suffixes + 1] = appearance.slug:sub(#'token' + 1)
  for _, variant in ipairs({ 'dark', 'light' }) do
    local filename = appearance.slug .. '-' .. variant .. '-theme.el'
    truthy(emacs_readme:find('`' .. filename .. '`', 1, true), 'Emacs README omits ' .. filename)
    -- Line numbers scale with text-scale-mode only through `default`.
    local emacs_theme = read_text('contrib/emacs/' .. filename)
    truthy(
      emacs_theme:find('`(line-number                       ((,class (:inherit default ', 1, true),
      filename .. ' line-number does not inherit default'
    )
    truthy(
      emacs_theme:find('`(line-number-current-line          ((,class (:inherit line-number ', 1, true),
      filename .. ' line-number-current-line does not inherit line-number'
    )
    -- Eglot applies modifier faces above the token type, so modifiers that
    -- Neovim leaves alone must not repaint the token.
    truthy(
      emacs_theme:find('`(eglot-semantic-declaration        ((,class ())))', 1, true),
      filename .. ' eglot-semantic-declaration is not empty'
    )
    -- Regular faces state normal weight and slant so stacked faces cannot
    -- make them bold or italic.
    truthy(
      emacs_theme:find('`%(font%-lock%-string%-face%s+%(%(,class %(:foreground ,[%w%-]+ :weight normal :slant normal'),
      filename .. ' font-lock-string-face does not reset weight and slant'
    )
    -- Tree-sitter Markdown headings follow the same heading cycle.
    for level = 1, 6 do
      local ts = emacs_theme:match('`%(markdown%-ts%-heading%-' .. level .. '%s+%(%(,class %(:foreground ,([%w%-]+)')
      local classic =
        emacs_theme:match('`%(markdown%-header%-face%-' .. level .. '%s+%(%(,class %(:foreground ,([%w%-]+)')
      truthy(ts, filename .. ' markdown-ts-heading-' .. level .. ' has no foreground')
      equal(ts, classic, filename .. ' markdown-ts-heading-' .. level)
    end
    -- The byte compiler warns about unused lexical bindings.
    local bindings, body = emacs_theme:match('%(let (%b())(.*)$')
    truthy(bindings, filename .. ' has no let block')
    for key in bindings:gmatch('%(([%w-]+)%s+"#') do
      local pattern = ',' .. key:gsub('%-', '%%-') .. '[%s)]'
      truthy(body:find(pattern), filename .. ' binds unused color ' .. key)
    end
    -- Terminal faces follow the same ANSI mapping as every other generated theme.
    local palette = require(appearance.palette)(variant)
    local term = require('token.terminal').colors(palette, variant == 'dark', appearance.name)
    local bound = {}
    for key, value in bindings:gmatch('%(([%w-]+)%s+"(#%x+)"') do
      bound[key] = value
    end
    for index, slot in ipairs(ansi_slots) do
      for _, prefix in ipairs({ 'ansi-color-', 'vterm-color-' }) do
        local face = prefix .. slot
        local foreground, background =
          body:match('`%(' .. vim.pesc(face) .. '%s+%(%(,class %(:foreground ,([%w%-]+) :background ,([%w%-]+)')
        equal(foreground and bound[foreground], term[index - 1], filename .. ' ' .. face)
        equal(background and bound[background], term[index - 1], filename .. ' ' .. face .. ' background')
      end
    end
  end
end
local emacs_copy_glob = 'token{' .. table.concat(emacs_suffixes, ',') .. '}-{dark,light}-theme.el'
truthy(emacs_readme:find(emacs_copy_glob, 1, true), 'Emacs copy command omits a registered appearance')

-- Hermes emits a deliberately small YAML subset with JSON-quoted values.
local hermes_roles = {
  fg0 = { 'banner_text', 'prompt', 'status_bar_text' },
  fg2 = { 'banner_dim', 'status_bar_dim' },
  fg3 = { 'banner_border', 'input_rule', 'response_border', 'session_border' },
  accent = { 'banner_title', 'ui_accent', 'status_bar_strong' },
  accent2 = { 'banner_accent', 'ui_label', 'session_label' },
  bg1 = { 'status_bar_bg', 'voice_status_bg', 'completion_menu_bg', 'completion_menu_meta_bg' },
  sel = { 'selection_bg', 'completion_menu_current_bg', 'completion_menu_meta_current_bg' },
  green = { 'ui_ok', 'status_bar_good' },
  red = { 'ui_error', 'status_bar_critical', 'status_bar_bad' },
  yellow = { 'ui_warn', 'status_bar_warn' },
  blue = { 'shell_dollar' },
}
for _, appearance in ipairs(appearances) do
  for _, variant in ipairs({ 'dark', 'light' }) do
    local name = appearance.slug .. '-' .. variant
    local source = read_text('contrib/hermes/' .. name .. '.yaml')
    local skin, section = {}, nil
    for line in source:gmatch('[^\n]+') do
      local key = line:match('^([%w_]+):$')
      if key then
        skin[key], section = {}, key
      else
        local indent, field, value = line:match('^(%s*)([%w_]+): (.+)$')
        if field then
          local target = indent == '' and skin or skin[section]
          truthy(target[field] == nil, 'duplicate Hermes key: ' .. field)
          target[field] = vim.json.decode(value)
        end
      end
    end
    equal(skin.name, name, 'Hermes skin name')
    local palette = require(appearance.palette)(variant)
    local count = 0
    for role, fields in pairs(hermes_roles) do
      for _, field in ipairs(fields) do
        equal(skin.colors[field], palette[role], name .. ' ' .. field)
        count = count + 1
      end
    end
    equal(#vim.tbl_keys(skin.colors), count, 'Hermes color coverage')
    local frames = {}
    for code = 0xf0a9e, 0xf0aa5 do
      frames[#frames + 1] = vim.fn.nr2char(code)
    end
    equal(skin.spinner.waiting_faces, frames, 'Hermes waiting frames')
    equal(skin.spinner.thinking_faces, frames, 'Hermes thinking frames')
    equal(skin.spinner.wings, { { '', '' } }, 'Hermes empty wing pair')
    equal(skin.spinner.thinking_verbs, { 'thinking', 'planning', 'checking' }, 'Hermes verbs')
    equal(skin.branding, {
      agent_name = 'Hermes Agent',
      welcome = 'Welcome to Hermes Agent! Type your message or /help for commands.',
      goodbye = 'Goodbye! 󰛓',
      response_label = ' 󰛓 Hermes ',
      prompt_symbol = '󰅂',
      help_header = '󰘥 Available Commands',
    }, 'Hermes branding')
    equal(skin.banner_logo, nil, name .. ' inherits the Hermes logo')
    equal(skin.banner_hero, nil, name .. ' inherits the Hermes hero for TUI column sizing')
    equal(skin.tool_emojis.terminal, vim.fn.nr2char(0xf018d), 'Hermes terminal icon')
    equal(skin.tool_emojis.web_search, vim.fn.nr2char(0xf0349), 'Hermes search icon')
    equal(skin.tool_emojis.read_file, vim.fn.nr2char(0xf09ee), 'Hermes file icon')
    equal(skin.tool_emojis.patch, vim.fn.nr2char(0xf11e8), 'Hermes edit icon')
  end
end
equal(#vim.fn.glob(root .. '/contrib/hermes/*.yaml', false, true), #appearances * 2, 'Hermes file inventory')

local pi_vars = {
  bg0 = 'bg0',
  bg1 = 'bg1',
  bg2 = 'bg2',
  bg3 = 'bg3',
  bg4 = 'bg4',
  bg5 = 'bg5',
  fg0 = 'fg0',
  fg1 = 'fg1',
  fg2 = 'fg2',
  fg3 = 'fg3',
  comment = 'comment',
  accent = 'accent',
  accent2 = 'accent2',
  blue = 'blue',
  green = 'green',
  red = 'red',
  yellow = 'yellow',
  purple = 'purple',
  cyan = 'cyan',
  orange = 'orange',
  selection = 'sel',
  diffAdd = 'diff_add',
  diffDel = 'diff_del',
}
local pi_colors = {
  accent = 'accent',
  border = 'fg3',
  borderAccent = 'accent',
  borderMuted = 'bg5',
  success = 'green',
  error = 'red',
  warning = 'yellow',
  muted = 'fg2',
  dim = 'fg3',
  text = 'fg0',
  thinkingText = 'fg2',
  selectedBg = 'selection',
  userMessageBg = 'bg4',
  userMessageText = 'fg0',
  customMessageBg = 'bg5',
  customMessageText = 'fg0',
  customMessageLabel = 'purple',
  toolPendingBg = 'bg2',
  toolSuccessBg = 'diffAdd',
  toolErrorBg = 'diffDel',
  toolTitle = 'fg0',
  toolOutput = 'fg2',
  mdHeading = 'accent',
  mdLink = 'blue',
  mdLinkUrl = 'blue',
  mdCode = 'green',
  mdCodeBlock = 'green',
  mdCodeBlockBorder = 'fg3',
  mdQuote = 'fg2',
  mdQuoteBorder = 'fg3',
  mdHr = 'fg3',
  mdListBullet = 'accent2',
  toolDiffAdded = 'green',
  toolDiffRemoved = 'red',
  toolDiffContext = 'fg2',
  syntaxComment = 'comment',
  syntaxKeyword = 'accent2',
  syntaxFunction = 'accent',
  syntaxVariable = 'fg0',
  syntaxString = 'green',
  syntaxNumber = 'orange',
  syntaxType = 'blue',
  syntaxOperator = 'fg1',
  syntaxPunctuation = 'comment',
  thinkingOff = 'fg3',
  thinkingMinimal = 'fg3',
  thinkingLow = 'blue',
  thinkingMedium = 'cyan',
  thinkingHigh = 'purple',
  thinkingXhigh = 'accent',
  thinkingMax = 'accent',
  bashMode = 'green',
}

-- Generated schemas and visible shell roles stay aligned with their supported tools.
local generated_json = { 'contrib/vscode/package.json' }
for _, appearance in ipairs(appearances) do
  local obsidian_prefix = appearance.name == 'token' and 'contrib/obsidian/'
    or 'contrib/obsidian/' .. appearance.slug .. '/'
  generated_json[#generated_json + 1] = obsidian_prefix .. 'manifest.json'
  generated_json[#generated_json + 1] = 'contrib/windows-terminal/' .. appearance.slug .. '.json'

  for _, variant in ipairs({ 'dark', 'light' }) do
    local name = appearance.slug .. '-' .. variant
    local theme = vim.json.decode(read_text('contrib/pi/' .. name .. '.json'))
    local palette = require(appearance.palette)(variant)
    equal(theme['$schema'], require('gen_lib').pi_schema_url, name .. ' Pi schema')
    equal(theme.name, name, name .. ' Pi theme name')
    equal(#vim.tbl_keys(theme.vars), #vim.tbl_keys(pi_vars), name .. ' Pi variable coverage')
    for variable, role in pairs(pi_vars) do
      equal(theme.vars[variable], palette[role], name .. ' Pi variable ' .. variable)
    end
    equal(#vim.tbl_keys(theme.colors), #vim.tbl_keys(pi_colors), name .. ' Pi color coverage')
    local expected_colors = vim.deepcopy(pi_colors)
    local profile = require('token.appearance').roles(appearance.name, palette, variant == 'dark')
    if profile then
      local syntax_roles = {
        syntaxComment = 'comment',
        syntaxKeyword = 'control',
        syntaxFunction = 'definition',
        syntaxVariable = 'variable',
        syntaxString = 'literal',
        syntaxNumber = profile.syntax.number and 'number' or 'literal',
        syntaxType = 'type',
        syntaxOperator = 'operator',
        syntaxPunctuation = 'punctuation',
        mdLink = 'link',
        mdLinkUrl = 'link',
        mdCode = 'literal',
        mdCodeBlock = 'literal',
        mdQuote = 'quote',
        mdListBullet = 'control',
      }
      for color, role in pairs(syntax_roles) do
        expected_colors[color] = profile.syntax[role].fg
      end
      expected_colors.mdHeading = profile.headings[1]
    end
    for color, expected in pairs(expected_colors) do
      local actual = theme.colors[color]
      truthy(theme.vars[actual] or actual:match('^#%x%x%x%x%x%x$'), name .. ' Pi color reference ' .. color)
      equal(theme.vars[actual] or actual, theme.vars[expected] or expected, name .. ' Pi color ' .. color)
    end
    equal(theme.export, {
      pageBg = palette.bg0,
      cardBg = palette.bg2,
      infoBg = palette.diff_change,
    }, name .. ' Pi export colors')
  end

  local obsidian_css = read_text(obsidian_prefix .. 'theme.css')
  local hsl_values = 0
  for property, value in obsidian_css:gmatch('(%-%-accent%-%a): ([^;]+);') do
    hsl_values = hsl_values + 1
    local number = value:gsub('%%$', '')
    truthy(not number:match('%.%d*0$'), 'padded Obsidian HSL value for ' .. property .. ': ' .. value)
  end
  equal(hsl_values, 6, 'Obsidian HSL property count for ' .. appearance.name)
end
for _, path in ipairs(generated_json) do
  truthy(vim.json.decode(read_text(path)), 'invalid generated JSON: ' .. path)
end
for _, appearance in ipairs(appearances) do
  for _, variant in ipairs({ 'dark', 'light' }) do
    for _, path in ipairs({
      'contrib/carapace/' .. appearance.slug .. '-' .. variant .. '.json',
      'contrib/vscode/themes/' .. appearance.slug .. '-' .. variant .. '-color-theme.json',
    }) do
      truthy(vim.json.decode(read_text(path)), 'invalid generated JSON: ' .. path)
    end

    local share = read_text('contrib/chatgpt/' .. appearance.slug .. '-' .. variant .. '.txt')
    local payload = share:match('^codex%-theme%-v1:(.+)%s*$')
    truthy(
      payload and vim.json.decode(payload),
      'invalid ChatGPT share payload for ' .. appearance.name .. ' ' .. variant
    )

    local sublime = read_text('contrib/sublime/' .. appearance.slug .. '-' .. variant .. '.sublime-color-scheme')
    sublime = sublime:gsub('^//[^\n]*\n', '', 1)
    truthy(vim.json.decode(sublime), 'invalid Sublime scheme for ' .. appearance.name .. ' ' .. variant)
  end
end

local typography = require('token.typography')
local typography_valid, typography_error = typography.validate()
truthy(typography_valid, 'duplicate runtime typography mapping: ' .. (typography_error or 'unknown'))

-- Every appearance shares Token Ultra's final runtime typography, including plugin groups.
local function final_attributes(background, colorscheme)
  local _, groups = require('token.theme').build(background, colorscheme)
  local result = {}
  for name in pairs(groups) do
    local group, seen = groups[name], {}
    while group and group.link and not seen[group.link] do
      seen[group.link] = true
      group = groups[group.link]
    end
    local attributes = {}
    for _, attribute in ipairs({ 'bold', 'italic', 'underline', 'undercurl', 'strikethrough' }) do
      attributes[attribute] = group and group[attribute] or nil
    end
    result[name] = attributes
  end
  return result
end

token.setup({ plugins = { all = true } })
for _, background in ipairs({ 'dark', 'light' }) do
  local expected = final_attributes(background, 'token-ultra')
  for _, appearance in ipairs(appearances) do
    local actual = final_attributes(background, appearance.name)
    for _, name in ipairs(sorted_keys(vim.tbl_extend('force', {}, expected, actual))) do
      equal(
        actual[name] or {},
        expected[name] or {},
        appearance.name .. ' ' .. background .. ' typography differs from Token Ultra for ' .. name
      )
    end
  end
end
token.setup()

local function expected_semantic_colors(appearance, palette, variant)
  local profile = require('token.appearance').roles(appearance.name, palette, variant == 'dark')
  if profile then
    local syntax = profile.syntax
    return {
      comment = syntax.comment.fg,
      control = syntax.control.fg,
      definition = syntax.definition.fg,
      call = syntax.call.fg,
      type = syntax.type.fg,
      builtin = syntax.builtin.fg,
      property = (syntax.property or syntax.variable).fg,
      string = syntax.literal.fg,
      literal = syntax.literal.fg,
      number = (syntax.number or syntax.literal).fg,
      operator = syntax.operator.fg,
      link = syntax.link.fg,
      heading = profile.headings[1],
    }
  end

  return {
    comment = palette.comment,
    control = palette.accent2,
    definition = palette.accent,
    call = palette.accent,
    type = palette.blue,
    builtin = palette.accent,
    property = palette.property,
    string = palette.green,
    literal = palette.purple,
    number = palette.orange,
    operator = palette.fg1,
    link = palette.blue,
    heading = palette.accent,
  }
end

for _, appearance in ipairs(appearances) do
  for _, variant in ipairs({ 'dark', 'light' }) do
    local palette = require(appearance.palette)(variant)
    local expected = expected_semantic_colors(appearance, palette, variant)
    local theme =
      vim.json.decode(read_text('contrib/vscode/themes/' .. appearance.slug .. '-' .. variant .. '-color-theme.json'))
    for _, name in ipairs({ 'keyword', 'macro', 'type', 'function', 'string', 'number', 'property.readonly' }) do
      local role = typography.role('vscode', name)
      local semantic = theme.semanticTokenColors[name]
      truthy(type(semantic) == 'table' and type(semantic.foreground) == 'string', 'VS Code color missing for ' .. name)
      for attribute, enabled in pairs(typography.attributes(role)) do
        equal(
          semantic[attribute],
          enabled,
          'VS Code ' .. name .. ' typography for ' .. appearance.name .. ' ' .. variant
        )
      end
    end
    -- Readonly exceptions follow Neovim's @variable.parameter and @variable.
    local profile = require('token.appearance').roles(appearance.name, palette, variant == 'dark')
    local readonly_exceptions = {
      ['parameter.readonly'] = profile and profile.syntax.parameter.fg or palette.fg1,
    }
    for _, language in ipairs({ 'lua', 'javascript', 'javascriptreact', 'typescript', 'typescriptreact' }) do
      readonly_exceptions['variable.readonly:' .. language] = profile and profile.syntax.variable.fg or palette.fg0
    end
    for name, color in pairs(readonly_exceptions) do
      local semantic = theme.semanticTokenColors[name]
      local label = 'VS Code ' .. name .. ' for ' .. appearance.name .. ' ' .. variant
      equal(semantic and semantic.foreground, color, label)
      for attribute, enabled in pairs(typography.attributes('regular')) do
        equal(semantic[attribute], enabled, label .. ' ' .. attribute)
      end
    end
    for _, modifier in ipairs({ 'declaration', 'definition' }) do
      local semantic = theme.semanticTokenColors['*.' .. modifier]
      for attribute, enabled in pairs(typography.attributes('regular')) do
        equal(semantic[attribute], enabled, 'VS Code definition typography for ' .. appearance.name .. ' ' .. variant)
      end
    end
    for _, selector in ipairs(typography.vscode_exact_selectors()) do
      local semantic = theme.semanticTokenColors[selector]
      truthy(
        semantic,
        'VS Code exact semantic selector missing for ' .. selector .. ' ' .. appearance.name .. ' ' .. variant
      )
      equal(
        semantic.bold,
        typography.role('vscode', selector) == 'definition',
        'VS Code exact semantic bold for ' .. selector .. ' ' .. appearance.name .. ' ' .. variant
      )
      equal(
        semantic.italic,
        false,
        'VS Code exact semantic italic for ' .. selector .. ' ' .. appearance.name .. ' ' .. variant
      )
      equal(
        semantic.underline,
        false,
        'VS Code exact semantic underline for ' .. selector .. ' ' .. appearance.name .. ' ' .. variant
      )
    end
    for _, token_type in ipairs({
      'type',
      'class',
      'enum',
      'interface',
      'struct',
      'typeParameter',
      'function',
      'method',
    }) do
      local foreground = expected.definition
      -- Classic definitions inherit their base token color.
      if appearance.name == 'token' then
        foreground = nil
      end
      for _, modifier in ipairs({ 'declaration', 'definition' }) do
        local selector = token_type .. '.' .. modifier
        equal(
          theme.semanticTokenColors[selector].foreground,
          foreground,
          'VS Code exact semantic foreground for ' .. selector .. ' ' .. appearance.name .. ' ' .. variant
        )
      end
    end
    truthy(theme.semanticTokenColors['*.deprecated'].strikethrough, 'VS Code deprecated state missing')
    truthy(theme.semanticTokenColors['*.async'].italic, 'VS Code async state missing')
    truthy(theme.semanticTokenColors['*.static'].italic, 'VS Code static state missing')
    truthy(theme.semanticTokenColors['*.abstract'].italic, 'VS Code abstract state missing')
  end
end

for _, appearance in ipairs(appearances) do
  local git_config = vim
    .system({ 'git', 'config', '--file', root .. '/contrib/delta/' .. appearance.slug .. '.gitconfig', '--list' }, {
      text = true,
    })
    :wait()
  equal(git_config.code, 0, 'invalid delta Git config: ' .. (git_config.stderr or ''))
end
local installer_syntax = vim
  .system({ 'bash', '-n', root .. '/scripts/install_vscode_theme.sh' }, { text = true })
  :wait()
equal(installer_syntax.code, 0, 'invalid VS Code installer syntax: ' .. (installer_syntax.stderr or ''))

local carapace_keys = {
  'Description',
  'Error',
  'FlagArg',
  'FlagMultiArg',
  'FlagNoArg',
  'FlagOptArg',
  'Highlight1',
  'Highlight10',
  'Highlight11',
  'Highlight12',
  'Highlight2',
  'Highlight3',
  'Highlight4',
  'Highlight5',
  'Highlight6',
  'Highlight7',
  'Highlight8',
  'Highlight9',
  'KeywordAmbiguous',
  'KeywordNegative',
  'KeywordPositive',
  'KeywordUnknown',
  'LogLevelCritical',
  'LogLevelDebug',
  'LogLevelError',
  'LogLevelFatal',
  'LogLevelInfo',
  'LogLevelTrace',
  'LogLevelWarning',
  'Usage',
  'Value',
}
table.sort(carapace_keys)
for _, appearance in ipairs(appearances) do
  for _, variant in ipairs({ 'dark', 'light' }) do
    local decoded = vim.json.decode(read_text('contrib/carapace/' .. appearance.slug .. '-' .. variant .. '.json'))
    equal(
      sorted_keys(decoded.carapace),
      carapace_keys,
      'Carapace schema drift for ' .. appearance.name .. ' ' .. variant
    )
  end
end

local function simple_toml_sections(content)
  local sections = {}
  local current
  for line in content:gmatch('[^\r\n]+') do
    local section = line:match('^%[([^]]+)%]$')
    if section then
      current = {}
      sections[section] = current
    elseif current and not line:match('^%s*#') then
      local key, value = line:match('^([%w_]+)%s*=%s*(.-)%s*$')
      if key then
        local string_value = value:match('^"(.*)"$')
        if string_value then
          current[key] = string_value
        elseif value == 'true' then
          current[key] = true
        elseif value == 'false' then
          current[key] = false
        else
          error('unsupported generated TOML value: ' .. value, 0)
        end
      end
    end
  end
  return sections
end

local function expected_herdr_colors(palette)
  return {
    panel_bg = palette.bg1,
    sidebar_bg = palette.bg1,
    active_row_bg = palette.bg3,
    selection_bg = palette.sel,
    surface0 = palette.bg4,
    surface1 = palette.bg5,
    surface_dim = palette.bg2,
    overlay1 = palette.fg2,
    text = palette.fg0,
    subtext0 = palette.fg1,
    mauve = palette.purple,
    green = palette.green,
    yellow = palette.yellow,
    red = palette.red,
    blue = palette.blue,
    teal = palette.cyan,
    peach = palette.accent2,
  }
end

for _, appearance in ipairs(appearances) do
  local sections = simple_toml_sections(read_text('contrib/herdr/' .. appearance.slug .. '.toml'))
  equal(sorted_keys(sections), { 'theme', 'theme.custom.dark', 'theme.custom.light' }, 'Herdr table inventory')
  equal(sections.theme, {
    name = 'terminal',
    auto_switch = true,
    dark_name = 'terminal',
    light_name = 'terminal',
  }, 'Herdr theme settings for ' .. appearance.name)

  local palette_fn = require(appearance.palette)
  for _, variant in ipairs({ 'dark', 'light' }) do
    local colors = vim.deepcopy(sections['theme.custom.' .. variant])
    truthy(colors.accent and colors.overlay0, 'Herdr border tokens exist')
    colors.accent, colors.overlay0 = nil, nil
    equal(colors, expected_herdr_colors(palette_fn(variant)), 'Herdr colors for ' .. appearance.name .. ' ' .. variant)
  end
end

-- tuicr rejects a local theme that lacks any of these keys (tuicr 0.28,
-- LOCAL_THEME_KEYS minus the optional selection_marker).
local tuicr_keys = {
  'bg_highlight',
  'border_focused',
  'border_unfocused',
  'branch_name',
  'comment_issue',
  'comment_note',
  'comment_praise',
  'comment_suggestion',
  'cursor_color',
  'cursor_line_bg',
  'diff_add',
  'diff_add_bg',
  'diff_context',
  'diff_del',
  'diff_del_bg',
  'diff_hunk_header',
  'expanded_context_fg',
  'fg_dim',
  'fg_primary',
  'fg_secondary',
  'file_added',
  'file_deleted',
  'file_modified',
  'file_renamed',
  'help_indicator',
  'message_error_bg',
  'message_error_fg',
  'message_info_bg',
  'message_info_fg',
  'message_warning_bg',
  'message_warning_fg',
  'mode_bg',
  'mode_fg',
  'panel_bg',
  'pending',
  'reviewed',
  'status_bar_bg',
  'syntax_add_bg',
  'syntax_del_bg',
  'syntax_theme',
  'update_badge_bg',
  'update_badge_fg',
}

for _, appearance in ipairs(appearances) do
  for _, variant in ipairs({ 'dark', 'light' }) do
    local name = appearance.slug .. '-' .. variant
    local label = 'tuicr ' .. name
    local values = {}
    for line in read_text('contrib/tuicr/' .. name .. '.toml'):gmatch('[^\r\n]+') do
      local key, value = line:match('^([%w_]+) = "(.-)"$')
      if key then
        values[key] = value
      end
    end
    equal(sorted_keys(values), tuicr_keys, label .. ' key inventory')
    equal(values.syntax_theme, name .. '.tmTheme', label .. ' syntax theme')
    values.syntax_theme = nil
    for key, value in pairs(values) do
      truthy(value:match('^#%x%x%x%x%x%x$'), label .. ' ' .. key .. ' is #RRGGBB')
    end
    equal(
      read_text('contrib/tuicr/' .. name .. '.tmTheme'),
      read_text('contrib/bat/' .. name .. '.tmTheme'),
      label .. ' syntax theme matches bat'
    )
  end
end

local function fish_sections(content)
  local sections = {}
  local current
  for line in content:gmatch('[^\r\n]+') do
    local section = line:match('^%[([^]]+)%]$')
    if section then
      current = {}
      sections[section] = current
    elseif current then
      local key, value = line:match('^(fish_%S+)%s+(.+)$')
      if key then
        current[key] = value
      end
    end
  end
  return sections
end

for _, appearance in ipairs(appearances) do
  local fish = fish_sections(read_text('contrib/fish/' .. appearance.slug .. '.theme'))
  local palette_fn = require(appearance.palette)
  for _, variant in ipairs({ 'dark', 'light', 'unknown' }) do
    local palette_variant = variant == 'unknown' and 'dark' or variant
    local palette = palette_fn(palette_variant)
    equal(fish[variant].fish_color_cwd_root, palette.red:sub(2), 'Fish root cwd color for ' .. appearance.name)
    equal(fish[variant].fish_color_status, palette.red:sub(2), 'Fish status color for ' .. appearance.name)
    equal(fish[variant].fish_color_history_current, palette.accent:sub(2), 'Fish history color for ' .. appearance.name)
    local profile = require('token.appearance').roles(appearance.name, palette, palette_variant == 'dark')
    local keyword = (profile and profile.syntax.control.fg or palette.accent2):sub(2)
    equal(fish[variant].fish_color_keyword, keyword .. ' --bold', 'Fish keyword style for ' .. appearance.name)
    equal(
      fish[variant].fish_color_comment,
      palette.comment:sub(2) .. ' --italics',
      'Fish comment style for ' .. appearance.name
    )
  end

  for _, variant in ipairs({ 'dark', 'light' }) do
    local palette = palette_fn(variant)
    local zsh = read_text('contrib/zsh/' .. appearance.slug .. '-' .. variant .. '.zsh')
    local profile = require('token.appearance').roles(appearance.name, palette, variant == 'dark')
    local r = profile and profile.syntax
    local keyword = (r and r.control.fg or palette.accent2):sub(2)
    local styles = {
      ['reserved-word'] = 'fg=#' .. keyword .. ',bold',
      ['exec-descriptor'] = 'fg=#' .. keyword,
      ['comment'] = 'fg=#' .. palette.comment:sub(2) .. ',italic',
      ['subtle-bg'] = 'bg=#' .. palette.match:sub(2),
      ['optarg-string'] = 'fg=#' .. (r and r.literal.fg or palette.green):sub(2),
      ['optarg-number'] = 'fg=#' .. (r and (r.number or r.literal).fg or palette.orange):sub(2),
      ['recursive-base'] = 'none',
    }
    for name, style in pairs(styles) do
      local assignment = 'FAST_HIGHLIGHT_STYLES[' .. name .. "]='" .. style .. "'"
      truthy(zsh:find(assignment, 1, true), 'missing Zsh style ' .. name .. ' for ' .. appearance.name)
    end
  end
end

-- fzf colors: the stripe options are opt-in and stay out of the applied colors.
for _, appearance in ipairs(appearances) do
  local palette_fn = require(appearance.palette)
  for _, variant in ipairs({ 'dark', 'light' }) do
    local palette = palette_fn(variant)
    local label = appearance.name .. ' ' .. variant
    local stripe = '--color=alt-bg:' .. palette.bg4 .. ',alt-gutter:' .. palette.bg4
    local base = 'contrib/fzf/' .. appearance.slug .. '-' .. variant
    local zsh = read_text(base .. '.zsh')
    local fish = read_text(base .. '.fish')
    truthy(zsh:find('_FZF_THEME_STRIPE_OPTS="' .. stripe .. '"', 1, true), 'zsh stripe options for ' .. label)
    truthy(fish:find("set -g _FZF_THEME_STRIPE_OPTS '" .. stripe .. "'", 1, true), 'fish stripe options for ' .. label)
    for name, content in pairs({ zsh = zsh, fish = fish }) do
      equal(select(2, content:gsub('alt%-bg:', '')), 1, 'alt-bg appears once in fzf ' .. name .. ' for ' .. label)
      equal(
        select(2, content:gsub('alt%-gutter:', '')),
        1,
        'alt-gutter appears once in fzf ' .. name .. ' for ' .. label
      )
      truthy(
        content:find('query:' .. palette.fg0 .. ':regular', 1, true),
        'fzf query color and regular weight in ' .. name .. ' for ' .. label
      )
      truthy(content:find('footer:' .. palette.fg2, 1, true), 'fzf footer color in ' .. name .. ' for ' .. label)
    end
    local applied = zsh:match('_FZF_THEME_OPTS="\\\n(.-)\n"')
    truthy(applied and not applied:find('alt-', 1, true), 'applied fzf zsh colors exclude stripes for ' .. label)
    local tab = read_text('contrib/zsh/' .. appearance.slug .. '-' .. variant .. '.zsh')
    truthy(tab:find('footer:' .. palette.fg2, 1, true), 'fzf-tab footer color for ' .. label)
    truthy(tab:find('query:' .. palette.fg0 .. ':regular', 1, true), 'fzf-tab query regular weight for ' .. label)
    truthy(not tab:find('alt-', 1, true), 'fzf-tab flags exclude stripes for ' .. label)
  end
  load_theme('dark', appearance.name)
  token.setup({ plugins = { fzf = true } })
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    equal(
      hl('FzfLuaFzfAltBg').bg,
      tonumber(palette_fn(background).bg4:sub(2), 16),
      'FzfLuaFzfAltBg uses bg4 for ' .. appearance.name .. ' ' .. background
    )
    -- The shell colors match the FzfLuaFzf* groups that fzf-lua maps.
    local fzf_groups = {
      fg = { 'FzfLuaFzfNormal', 'fg' },
      bg = { 'FzfLuaFzfNormal', 'bg' },
      hl = { 'FzfLuaFzfMatch', 'fg' },
      ['fg+'] = { 'FzfLuaFzfNormal', 'fg' },
      ['bg+'] = { 'FzfLuaFzfCursorLine', 'bg' },
      ['hl+'] = { 'FzfLuaFzfMatch', 'fg' },
      info = { 'FzfLuaFzfInfo', 'fg' },
      border = { 'FzfLuaFzfBorder', 'fg' },
      gutter = { 'FzfLuaFzfGutter', 'bg' },
      query = { 'FzfLuaFzfQuery', 'fg' },
      prompt = { 'FzfLuaFzfPrompt', 'fg' },
      pointer = { 'FzfLuaFzfPointer', 'fg' },
      marker = { 'FzfLuaFzfMarker', 'fg' },
      spinner = { 'FzfLuaFzfSpinner', 'fg' },
      header = { 'FzfLuaFzfHeader', 'fg' },
      separator = { 'FzfLuaFzfSeparator', 'fg' },
      scrollbar = { 'FzfLuaFzfScrollbar', 'fg' },
    }
    local shell = read_text('contrib/fzf/' .. appearance.slug .. '-' .. background .. '.zsh')
    for name, group in pairs(fzf_groups) do
      local color = shell:match('[ ,=]' .. name:gsub('%p', '%%%0') .. ':(#%x+)')
      equal(
        color,
        string.format('#%06x', hl(group[1])[group[2]]),
        'fzf ' .. name .. ' matches ' .. group[1] .. ' for ' .. appearance.name .. ' ' .. background
      )
    end
  end
end
token.setup()

local vscode_package = vim.json.decode(read_text('contrib/vscode/package.json'))
equal(#vscode_package.contributes.themes, #appearances * 2, 'VS Code package theme inventory')
for index, appearance in ipairs(appearances) do
  for offset, variant in ipairs({ 'Dark', 'Light' }) do
    equal(
      vscode_package.contributes.themes[(index - 1) * 2 + offset].label,
      appearance.display_name .. ' ' .. variant,
      'VS Code label for ' .. appearance.name .. ' ' .. variant
    )
  end
end
local vscode_flint = vim.json.decode(read_text('contrib/vscode/themes/token-flint-dark-color-theme.json'))
local flint_rules = {}
for _, rule in ipairs(vscode_flint.tokenColors) do
  flint_rules[rule.name] = rule.settings
end
equal(flint_rules['Function definition'].fontStyle, 'bold', 'VS Code Flint definition typography')
equal(flint_rules['Function call'].fontStyle, '', 'VS Code Flint call typography')
equal(flint_rules['Type reference'].fontStyle, '', 'VS Code Flint reference typography')
equal(
  vim.json.decode(read_text('contrib/obsidian/token-flint/manifest.json')).name,
  'Token Flint',
  'Obsidian Flint name'
)
local windows_flint = vim.json.decode(read_text('contrib/windows-terminal/token-flint.json')).schemes
equal(windows_flint[1].name, 'Token Flint Dark', 'Windows Terminal Flint dark name')
equal(windows_flint[2].name, 'Token Flint Light', 'Windows Terminal Flint light name')
-- Regular-role Emacs faces state every font attribute as off.
local emacs_regular = ' :weight normal :slant normal :underline nil)))'
local emacs_definition = ' :weight bold :slant normal :underline nil)))'
local emacs_flint = read_text('contrib/emacs/token-flint-dark-theme.el')
truthy(
  emacs_flint:find('font-lock-function-name-face      ((,class (:foreground ,accent' .. emacs_definition, 1, true),
  'Emacs Flint definition typography'
)
truthy(
  emacs_flint:find('font-lock-function-call-face      ((,class (:foreground ,accent' .. emacs_regular, 1, true),
  'Emacs Flint call typography'
)
local temper_dark = require('token.palettes.temper')('dark')
local vscode_temper = vim.json.decode(read_text('contrib/vscode/themes/token-temper-dark-color-theme.json'))
local temper_rules = {}
for _, rule in ipairs(vscode_temper.tokenColors) do
  temper_rules[rule.name] = rule.settings
end
equal(temper_rules['Function definition'].fontStyle, 'bold', 'VS Code Temper definition typography')
equal(temper_rules['Function call'].fontStyle, '', 'VS Code Temper call typography')
equal(temper_rules['String'].fontStyle, '', 'VS Code Temper literal typography')
equal(temper_rules['String'].foreground, temper_dark.accent, 'VS Code Temper literal color')
equal(temper_rules['Type reference'].fontStyle, '', 'VS Code Temper reference typography')
equal(temper_rules['Type reference'].foreground, temper_dark.fg1, 'VS Code Temper type reference color')
equal(temper_rules.Exception.foreground, temper_dark.red, 'VS Code Temper exception color')
equal(
  vim.json.decode(read_text('contrib/obsidian/token-temper/manifest.json')).name,
  'Token Temper',
  'Obsidian Temper name'
)
local windows_temper = vim.json.decode(read_text('contrib/windows-terminal/token-temper.json')).schemes
equal(windows_temper[1].name, 'Token Temper Dark', 'Windows Terminal Temper dark name')
equal(windows_temper[2].name, 'Token Temper Light', 'Windows Terminal Temper light name')
local emacs_temper = read_text('contrib/emacs/token-temper-dark-theme.el')
truthy(
  emacs_temper:find('font-lock-function-name-face      ((,class (:foreground ,accent' .. emacs_definition, 1, true),
  'Emacs Temper definition typography'
)
truthy(
  emacs_temper:find('font-lock-function-call-face      ((,class (:foreground ,accent' .. emacs_regular, 1, true),
  'Emacs Temper call typography'
)
truthy(
  emacs_temper:find('font-lock-type-face               ((,class (:foreground ,fg1' .. emacs_regular, 1, true),
  'Emacs Temper type grammar'
)
truthy(
  emacs_temper:find('font-lock-string-face             ((,class (:foreground ,accent' .. emacs_regular, 1, true),
  'Emacs Temper literal grammar'
)
local ultra_dark = require('token.palettes.ultra')('dark')
local vscode_ultra = vim.json.decode(read_text('contrib/vscode/themes/token-ultra-dark-color-theme.json'))
local ultra_rules = {}
for _, rule in ipairs(vscode_ultra.tokenColors) do
  ultra_rules[rule.name] = rule.settings
end
equal(ultra_rules['Function definition'].fontStyle, 'bold', 'VS Code Ultra definition typography')
equal(ultra_rules['Function call'].fontStyle, '', 'VS Code Ultra call typography')
equal(ultra_rules.String.fontStyle, '', 'VS Code Ultra literal typography')
equal(ultra_rules.String.foreground, ultra_dark.orange, 'VS Code Ultra literal color')
equal(ultra_rules['Type reference'].fontStyle, '', 'VS Code Ultra reference typography')
equal(ultra_rules['Type reference'].foreground, ultra_dark.fg1, 'VS Code Ultra type reference color')
equal(ultra_rules.Exception.foreground, ultra_dark.red, 'VS Code Ultra exception color')
equal(
  vim.json.decode(read_text('contrib/obsidian/token-ultra/manifest.json')).name,
  'Token Ultra',
  'Obsidian Ultra name'
)
local obsidian_ultra = read_text('contrib/obsidian/token-ultra/theme.css')
truthy(obsidian_ultra:find('--code-string: ' .. ultra_dark.orange .. ';', 1, true), 'Obsidian Ultra literal grammar')
truthy(obsidian_ultra:find('--h3-color: ' .. ultra_dark.blue .. ';', 1, true), 'Obsidian Ultra heading cycle')
local windows_ultra = vim.json.decode(read_text('contrib/windows-terminal/token-ultra.json')).schemes
equal(windows_ultra[1].name, 'Token Ultra Dark', 'Windows Terminal Ultra dark name')
equal(windows_ultra[2].name, 'Token Ultra Light', 'Windows Terminal Ultra light name')
local emacs_ultra = read_text('contrib/emacs/token-ultra-dark-theme.el')
truthy(
  emacs_ultra:find('font-lock-function-name-face      ((,class (:foreground ,accent' .. emacs_definition, 1, true),
  'Emacs Ultra definition typography'
)
truthy(
  emacs_ultra:find('font-lock-type-face               ((,class (:foreground ,fg1' .. emacs_regular, 1, true),
  'Emacs Ultra type grammar'
)
truthy(
  emacs_ultra:find('font-lock-string-face             ((,class (:foreground ,orange' .. emacs_regular, 1, true),
  'Emacs Ultra literal grammar'
)
truthy(
  emacs_ultra:find(
    'markdown-url-face                 ((,class (:foreground ,blue :weight normal :slant normal :underline t)))',
    1,
    true
  ),
  'Emacs Ultra link role'
)
local gtk_ultra = read_text('contrib/gtksourceview/token-ultra-dark.xml')
truthy(
  gtk_ultra:find('name="def:string" foreground="' .. ultra_dark.orange .. '"', 1, true),
  'GtkSourceView Ultra literal grammar'
)
truthy(
  gtk_ultra:find('name="def:function" foreground="' .. ultra_dark.accent .. '"', 1, true),
  'GtkSourceView Ultra definition grammar'
)
truthy(
  gtk_ultra:find('name="def:link-text" foreground="' .. ultra_dark.blue .. '" underline="single"', 1, true),
  'GtkSourceView Ultra link role'
)

local meridian_dark = require('token.palettes.meridian')('dark')
local vscode_meridian = vim.json.decode(read_text('contrib/vscode/themes/token-meridian-dark-color-theme.json'))
local meridian_rules = {}
for _, rule in ipairs(vscode_meridian.tokenColors) do
  meridian_rules[rule.name] = rule.settings
end
equal(meridian_rules.Keyword.foreground, meridian_dark.blue, 'VS Code Meridian keyword color')
equal(meridian_rules.Keyword.fontStyle, 'bold', 'VS Code Meridian keyword typography')
equal(meridian_rules.String.foreground, meridian_dark.green, 'VS Code Meridian string color')
equal(meridian_rules.Number.foreground, meridian_dark.green, 'VS Code Meridian number color')
equal(meridian_rules.Property.foreground, meridian_dark.orange, 'VS Code Meridian property color')
equal(meridian_rules['Function definition'].fontStyle, 'bold', 'VS Code Meridian definition typography')
equal(meridian_rules['Type definition'].fontStyle, 'bold', 'VS Code Meridian type definition typography')
equal(meridian_rules['Type reference'].fontStyle, '', 'VS Code Meridian type typography')
equal(meridian_rules['Built-in function'].fontStyle, '', 'VS Code Meridian built-in typography')
equal(
  vim.json.decode(read_text('contrib/obsidian/token-meridian/manifest.json')).name,
  'Token Meridian',
  'Obsidian Meridian name'
)
local obsidian_meridian = read_text('contrib/obsidian/token-meridian/theme.css')
truthy(obsidian_meridian:find('%-%-background%-primary: #272724;', 1, false), 'Obsidian Meridian Ultra background')
truthy(obsidian_meridian:find('%-%-h3%-color: #ea9d49;', 1, false), 'Obsidian Meridian heading color')

-- Melange's grammar: warm control flow, functions and operators; cool data.
for _, variant in ipairs({ 'dark', 'light' }) do
  local melange = require('token.palettes.melange')(variant)
  local vscode_melange =
    vim.json.decode(read_text('contrib/vscode/themes/token-melange-' .. variant .. '-color-theme.json'))
  local melange_rules = {}
  for _, rule in ipairs(vscode_melange.tokenColors) do
    melange_rules[rule.name] = rule.settings
  end
  local label = 'VS Code Melange ' .. variant
  equal(melange_rules.Keyword.foreground, melange.olive, label .. ' keyword color')
  equal(melange_rules['Function definition'].foreground, melange.accent, label .. ' definition color')
  equal(melange_rules.Operator.foreground, melange.orange, label .. ' operator color')
  equal(melange_rules.String.foreground, melange.blue, label .. ' string color')
  equal(melange_rules.Number.foreground, melange.purple, label .. ' number color')
  equal(melange_rules['Type reference'].foreground, melange.cyan, label .. ' type color')
  equal(melange_rules.Property.foreground, melange.property, label .. ' property color')
  local green = melange.green
  truthy(
    read_text('contrib/ripgrep/token-melange-' .. variant .. '.ripgreprc'):find(
      string.format('--colors=path:fg:0x%s,0x%s,0x%s', green:sub(2, 3), green:sub(4, 5), green:sub(6, 7)),
      1,
      true
    ),
    'ripgrep Melange ' .. variant .. ' path color'
  )
end
equal(
  vim.json.decode(read_text('contrib/obsidian/token-melange/manifest.json')).name,
  'Token Melange',
  'Obsidian Melange name'
)
local windows_melange = vim.json.decode(read_text('contrib/windows-terminal/token-melange.json')).schemes
equal(windows_melange[1].name, 'Token Melange Dark', 'Windows Terminal Melange dark name')
equal(windows_melange[2].name, 'Token Melange Light', 'Windows Terminal Melange light name')

local function xcode_rgba(hex, alpha)
  return string.format(
    '%.6f %.6f %.6f %g',
    tonumber(hex:sub(2, 3), 16) / 255,
    tonumber(hex:sub(4, 5), 16) / 255,
    tonumber(hex:sub(6, 7), 16) / 255,
    alpha or 1
  )
end

local function xcode_value(content, key)
  return content:match('<key>' .. key .. '</key>%s*<string>([^<]+)</string>')
end

for _, variant in ipairs({ 'dark', 'light' }) do
  local palette = require('token.palettes.ultra')(variant)
  local xcode = read_text('contrib/xcode/token-ultra-' .. variant .. '.xccolortheme')
  equal(
    xcode_value(xcode, 'DVTMarkupTextInlineCodeColor'),
    xcode_rgba(palette.orange, 0.7),
    'Xcode Ultra inline-code role for ' .. variant
  )
  equal(
    xcode_value(xcode, 'DVTMarkupTextOtherHeadingColor'),
    xcode_rgba(palette.blue),
    'Xcode Ultra heading cycle for ' .. variant
  )
end

-- Role-aware exports take their font attributes from the shared profile while
-- retaining the active appearance's foreground values.
for _, appearance in ipairs(appearances) do
  for _, variant in ipairs({ 'dark', 'light' }) do
    local label = appearance.name .. ' ' .. variant
    local palette = require(appearance.palette)(variant)
    local profile = require('token.appearance').roles(appearance.name, palette, variant == 'dark')
    local expected = expected_semantic_colors(appearance, palette, variant)
    local generic_link = profile and expected.link or palette.blue
    -- Heading cycles follow the role profile or, for classic Token, Neovim's
    -- Treesitter groups, so every format must agree with the runtime.
    local expected_headings = profile and profile.headings or {}
    if not profile then
      local treesitter = require('token.groups.treesitter')(palette)
      for level = 1, 6 do
        expected_headings[level] = treesitter['@markup.heading.' .. level].fg
      end
    end
    -- The foreground of the textmate rule that colors booleans: the rule that
    -- names the boolean scope, or else the one for `constant.language`.
    local function boolean_foreground(rules, foreground)
      local fallback
      for _, rule in ipairs(rules) do
        if rule.scope:find('constant.language.boolean', 1, true) then
          return foreground(rule)
        end
        if rule.scope:find('constant.language', 1, true) then
          fallback = rule
        end
      end
      return fallback and foreground(fallback)
    end
    -- The color a TextMate engine gives a scope: that of the longest selector
    -- the scope starts with.
    local function textmate_foreground(rules, scope)
      local foreground
      local longest = 0
      for _, rule in ipairs(rules) do
        for selector in rule.scope:gmatch('[^,%s]+') do
          if #selector > longest and vim.startswith(scope .. '.', selector .. '.') then
            longest = #selector
            foreground = (rule.settings or rule).foreground
          end
        end
      end
      return foreground
    end
    local constant_builtin = profile and expected.literal or palette.orange
    local textmate_scopes = {
      ['constant.language.null.js'] = constant_builtin,
      ['constant.language.python'] = constant_builtin,
      ['constant.language.undefined.js'] = constant_builtin,
      ['support.constant.property-value.css'] = expected.literal,
      ['support.type.property-name.css'] = expected.property,
      ['support.type.property-name.json'] = expected.property,
      ['support.type.vendored.property-name.css'] = expected.property,
      ['entity.name.tag.toml'] = expected.property,
      ['entity.name.tag.yaml'] = expected.property,
      ['entity.name.tag.html'] = profile and profile.syntax.tag.fg or palette.purple,
    }
    local vscode =
      vim.json.decode(read_text('contrib/vscode/themes/' .. appearance.slug .. '-' .. variant .. '-color-theme.json'))
    local vscode_rules = {}
    for _, rule in ipairs(vscode.tokenColors) do
      vscode_rules[rule.name] = rule.settings
    end
    for level = 1, 6 do
      equal(
        vscode_rules['Heading ' .. level].foreground,
        expected_headings[level],
        'VS Code heading ' .. level .. ' color ' .. label
      )
    end
    equal(
      boolean_foreground(vscode.tokenColors, function(rule)
        return rule.settings.foreground
      end),
      expected.number,
      'VS Code boolean color ' .. label
    )
    equal(vscode_rules.Keyword.fontStyle, 'bold', 'VS Code keyword typography ' .. label)
    equal(vscode_rules.Comment.fontStyle, 'italic', 'VS Code comment typography ' .. label)
    equal(vscode_rules.Keyword.foreground, expected.control, 'VS Code keyword color ' .. label)
    equal(vscode_rules.Comment.foreground, expected.comment, 'VS Code comment color ' .. label)
    equal(
      (vscode_rules['Function definition'] or vscode_rules.Function).foreground,
      expected.definition,
      'VS Code definition color ' .. label
    )
    equal(
      (vscode_rules['Function definition'] or vscode_rules.Function).fontStyle,
      'bold',
      'VS Code definition typography ' .. label
    )
    equal((vscode_rules['Type reference'] or vscode_rules.Type).fontStyle, '', 'VS Code type typography ' .. label)
    equal(vscode_rules['Function call'].fontStyle, '', 'VS Code call typography ' .. label)
    equal(vscode_rules.Operator.fontStyle, '', 'VS Code operator typography ' .. label)
    equal(vscode_rules['Declaration keyword'].fontStyle, 'bold', 'VS Code declaration keyword typography ' .. label)
    equal(vscode_rules['Declaration keyword'].foreground, expected.control, 'VS Code declaration keyword ' .. label)
    -- TextMate rules inherit fontStyle, so an unset style would leak bold into sub-scopes.
    for rule_name, settings in pairs(vscode_rules) do
      truthy(settings.fontStyle ~= nil, 'VS Code rule ' .. rule_name .. ' sets no fontStyle for ' .. label)
    end
    equal(
      (vscode_rules['Type reference'] or vscode_rules.Type).foreground,
      expected.type,
      'VS Code type color ' .. label
    )
    equal(
      (vscode_rules.Literal or vscode_rules.Constant).foreground,
      expected.literal,
      'VS Code literal color ' .. label
    )
    equal(vscode_rules['Markup link'].foreground, expected.link, 'VS Code link color ' .. label)
    for scope, color in pairs(textmate_scopes) do
      equal(textmate_foreground(vscode.tokenColors, scope), color, 'VS Code ' .. scope .. ' color ' .. label)
    end
    local vscode_preprocessor = vscode_rules.Preprocessor or vscode_rules.PreProc
    equal(vscode_preprocessor.fontStyle, 'bold', 'VS Code preprocessor typography ' .. label)
    equal(vscode_rules['Markup code'].fontStyle, '', 'VS Code markup code typography ' .. label)

    local sublime_source = read_text('contrib/sublime/' .. appearance.slug .. '-' .. variant .. '.sublime-color-scheme')
    sublime_source = sublime_source:gsub('^//[^\n]*\n', '', 1)
    local sublime = vim.json.decode(sublime_source)
    local sublime_rules = {}
    for _, rule in ipairs(sublime.rules) do
      sublime_rules[rule.name] = rule
    end
    for level = 1, 6 do
      equal(
        sublime_rules['Heading ' .. level].foreground,
        expected_headings[level],
        'Sublime heading ' .. level .. ' color ' .. label
      )
    end
    equal(
      boolean_foreground(sublime.rules, function(rule)
        return rule.foreground
      end),
      expected.number,
      'Sublime boolean color ' .. label
    )
    equal(sublime_rules.Keyword.font_style, 'bold', 'Sublime keyword typography ' .. label)
    equal(sublime_rules.Comment.font_style, 'italic', 'Sublime comment typography ' .. label)
    equal(sublime_rules.Keyword.foreground, expected.control, 'Sublime keyword color ' .. label)
    equal(sublime_rules.Comment.foreground, expected.comment, 'Sublime comment color ' .. label)
    equal(
      (sublime_rules['Function definition'] or sublime_rules.Function).foreground,
      expected.definition,
      'Sublime definition color ' .. label
    )
    equal(
      (sublime_rules['Function definition'] or sublime_rules.Function).font_style,
      'bold',
      'Sublime definition typography ' .. label
    )
    equal(
      (sublime_rules['Type reference'] or sublime_rules.Type).foreground,
      expected.type,
      'Sublime type color ' .. label
    )
    equal(
      (sublime_rules.Literal or sublime_rules.Constant).foreground,
      expected.literal,
      'Sublime literal color ' .. label
    )
    equal(sublime_rules['Markup link'].foreground, expected.link, 'Sublime link color ' .. label)
    for scope, color in pairs(textmate_scopes) do
      equal(textmate_foreground(sublime.rules, scope), color, 'Sublime ' .. scope .. ' color ' .. label)
    end
    local sublime_preprocessor = sublime_rules.Preprocessor or sublime_rules.PreProc
    equal(sublime_preprocessor.font_style, 'bold', 'Sublime preprocessor typography ' .. label)
    equal(sublime_rules['Markup code'].font_style, '', 'Sublime markup code typography ' .. label)

    local gtk = read_text('contrib/gtksourceview/' .. appearance.slug .. '-' .. variant .. '.xml')
    truthy(gtk:find('name="def:keyword"[^>]*bold="true"'), 'GtkSourceView keyword typography ' .. label)
    truthy(gtk:find('name="def:comment"[^>]*italic="true"'), 'GtkSourceView comment typography ' .. label)
    truthy(not gtk:find('name="def:function"[^>]*bold="true"'), 'GtkSourceView definition typography ' .. label)
    local gtk_inline_code = gtk:match('name="def:inline%-code"[^>]*')
    truthy(gtk_inline_code, 'GtkSourceView inline-code style ' .. label)
    for attribute, enabled in pairs(typography.attributes('regular')) do
      equal(
        gtk_inline_code:match(attribute .. '="([^"]+)"'),
        enabled and (attribute == 'underline' and 'single' or 'true') or nil,
        'GtkSourceView inline-code ' .. attribute .. ' typography ' .. label
      )
    end
    truthy(
      gtk:find('name="def:keyword"[^>]*foreground="' .. expected.control .. '"'),
      'GtkSourceView keyword color ' .. label
    )
    truthy(
      gtk:find('name="def:comment"[^>]*foreground="' .. expected.comment .. '"'),
      'GtkSourceView comment color ' .. label
    )
    truthy(
      gtk:find('name="def:function"[^>]*foreground="' .. expected.definition .. '"'),
      'GtkSourceView definition color ' .. label
    )
    truthy(gtk:find('name="def:type"[^>]*foreground="' .. expected.type .. '"'), 'GtkSourceView type color ' .. label)
    truthy(
      gtk:find('name="def:constant"[^>]*foreground="' .. expected.literal .. '"'),
      'GtkSourceView literal color ' .. label
    )
    truthy(
      gtk:find('name="def:link%-destination"[^>]*foreground="' .. generic_link .. '"'),
      'GtkSourceView link color ' .. label
    )
    for _, style in ipairs({ 'number', 'decimal', 'base-n-integer', 'floating-point', 'complex' }) do
      truthy(
        gtk:find('name="def:' .. vim.pesc(style) .. '"[^>]*foreground="' .. expected.number .. '"'),
        'GtkSourceView ' .. style .. ' color ' .. label
      )
    end
    for style, color in pairs({
      statement = expected.control,
      boolean = expected.number,
      operator = expected.operator,
      heading = expected_headings[1],
      heading0 = expected_headings[1],
      heading1 = expected_headings[1],
      heading2 = expected_headings[2],
      heading3 = expected_headings[3],
      heading4 = expected_headings[4],
      heading5 = expected_headings[5],
      heading6 = expected_headings[6],
    }) do
      truthy(
        gtk:find('name="def:' .. style .. '"[^>]*foreground="' .. color .. '"'),
        'GtkSourceView ' .. style .. ' color ' .. label
      )
    end

    local obsidian_prefix = appearance.name == 'token' and 'contrib/obsidian/'
      or 'contrib/obsidian/' .. appearance.slug .. '/'
    local obsidian = read_text(obsidian_prefix .. 'theme.css')
    local obsidian_block = assert(obsidian:match('%.theme%-' .. variant .. '%s*{(.-)}'))
    for property, color in pairs({
      ['code-function'] = expected.call,
      ['code-keyword'] = expected.control,
      ['code-operator'] = expected.operator,
      ['code-property'] = expected.property,
      ['code-value'] = expected.number,
      ['link-color'] = expected.link,
      ['link-external-color'] = expected.link,
    }) do
      truthy(
        obsidian_block:find('--' .. property .. ': ' .. color:lower() .. ';', 1, true),
        'Obsidian ' .. property .. ' ' .. label
      )
    end
    if palette.blue ~= palette.accent then
      for _, property in ipairs({ 'link-color-hover', 'link-external-color-hover' }) do
        truthy(
          not obsidian_block:find('--' .. property .. ': ' .. expected.link:lower() .. ';', 1, true),
          'Obsidian ' .. property .. ' does not show on hover for ' .. label
        )
      end
    end
    for level = 1, 6 do
      truthy(
        obsidian_block:find('--h' .. level .. '-color: ' .. expected_headings[level]:lower() .. ';', 1, true),
        'Obsidian heading ' .. level .. ' ' .. label
      )
    end

    local emacs = read_text('contrib/emacs/' .. appearance.slug .. '-' .. variant .. '-theme.el')
    local emacs_colors = {}
    for key, value in emacs:gmatch('%(([%w%-]+)%s+"(#%x+)"') do
      emacs_colors[key] = value
    end
    for level = 1, 6 do
      for _, face in ipairs({ 'outline-', 'org-level-', 'markdown-header-face-' }) do
        local key = emacs:match('`%(' .. vim.pesc(face .. level) .. '%s+%(%(,class %([^\n]-:foreground ,([%w%-]+)')
        equal(key and emacs_colors[key], expected_headings[level], 'Emacs ' .. face .. level .. ' color ' .. label)
      end
    end
    local emacs_number = assert(emacs:match('font%-lock%-number%-face[^\n]*:foreground ,([%w%-]+)'))
    equal(emacs_colors[emacs_number], expected.number, 'Emacs number color ' .. label)
    local emacs_operator = assert(emacs:match('font%-lock%-operator%-face[^\n]*:foreground ,([%w%-]+)'))
    equal(emacs_colors[emacs_operator], expected.operator, 'Emacs operator color ' .. label)
    local zsh = read_text('contrib/zsh/' .. appearance.slug .. '-' .. variant .. '.zsh')
    if profile then
      truthy(zsh:find("[redirection]='fg=" .. expected.operator .. "'", 1, true), 'Zsh redirection color ' .. label)
    end
    for _, style in ipairs({ 'mathnum', 'for-loop-number' }) do
      truthy(
        zsh:find('[' .. style .. "]='fg=" .. expected.number .. "'", 1, true),
        'Zsh ' .. style .. ' color ' .. label
      )
    end
    truthy(emacs:find('font%-lock%-keyword%-face[^\n]*:weight bold'), 'Emacs keyword typography ' .. label)
    truthy(emacs:find('font%-lock%-comment%-face[^\n]*:slant italic'), 'Emacs comment typography ' .. label)
    truthy(emacs:find('markdown%-list%-face[^\n]*:weight bold'), 'Emacs list typography ' .. label)
    truthy(emacs:find('font%-lock%-function%-name%-face[^\n]*:weight bold'), 'Emacs definition typography ' .. label)

    local xcode = read_text('contrib/xcode/' .. appearance.slug .. '-' .. variant .. '.xccolortheme')
    local xcode_fonts = assert(xcode:match('<key>DVTSourceTextSyntaxFonts</key>%s*<dict>(.-)</dict>'))
    equal(xcode_value(xcode_fonts, 'xcode.syntax.keyword'), 'SFMono-Bold - 12.0', 'Xcode keyword typography ' .. label)
    equal(
      xcode_value(xcode_fonts, 'xcode.syntax.comment'),
      'SFMono-RegularItalic - 12.0',
      'Xcode comment typography ' .. label
    )
    equal(
      xcode_value(xcode_fonts, 'xcode.syntax.identifier.function'),
      variant == 'dark' and 'SFMono-Medium - 12.0' or 'SFMono-Regular - 12.0',
      'Xcode definition typography ' .. label
    )
    equal(xcode_value(xcode, 'xcode.syntax.keyword'), xcode_rgba(expected.control), 'Xcode keyword color ' .. label)
    equal(xcode_value(xcode, 'xcode.syntax.comment'), xcode_rgba(expected.comment), 'Xcode comment color ' .. label)
    equal(
      xcode_value(xcode, 'xcode.syntax.identifier.function'),
      xcode_rgba(profile and profile.syntax.call.fg or palette.accent),
      'Xcode definition color ' .. label
    )
    equal(xcode_value(xcode, 'xcode.syntax.identifier.type'), xcode_rgba(expected.type), 'Xcode type color ' .. label)
    equal(xcode_value(xcode, 'xcode.syntax.string'), xcode_rgba(expected.string), 'Xcode literal color ' .. label)
    equal(xcode_value(xcode, 'xcode.syntax.number'), xcode_rgba(expected.number), 'Xcode number color ' .. label)
    equal(xcode_value(xcode, 'xcode.syntax.url'), xcode_rgba(expected.link), 'Xcode link color ' .. label)
    equal(
      xcode_value(xcode, 'xcode.syntax.identifier.class.system'),
      xcode_rgba(profile and expected.builtin or expected.type),
      'Xcode system class color ' .. label
    )
    equal(
      xcode_value(xcode, 'DVTMarkupTextPrimaryHeadingFont'),
      '.AppleSystemUIFontBold - 24.0',
      'Xcode primary heading typography ' .. label
    )
    equal(
      xcode_value(xcode, 'DVTMarkupTextSecondaryHeadingFont'),
      '.AppleSystemUIFontBold - 18.0',
      'Xcode secondary heading typography ' .. label
    )
    equal(
      xcode_value(xcode, 'DVTMarkupTextOtherHeadingFont'),
      '.AppleSystemUIFontBold - 14.0',
      'Xcode other heading typography ' .. label
    )
    for key, level in pairs({
      DVTMarkupTextPrimaryHeadingColor = 1,
      DVTMarkupTextSecondaryHeadingColor = 2,
      DVTMarkupTextOtherHeadingColor = 3,
    }) do
      equal(xcode_value(xcode, key), xcode_rgba(expected_headings[level]), 'Xcode ' .. key .. ' ' .. label)
    end

    local bat = read_text('contrib/bat/' .. appearance.slug .. '-' .. variant .. '.tmTheme')
    -- Read each rule's own settings, so another rule's style cannot satisfy the check.
    local function bat_font_style(rule)
      local settings = assert(
        bat:match('<string>' .. rule .. '</string>.-<key>settings</key>%s*<dict>(.-)</dict>'),
        'Bat rule missing: ' .. rule
      )
      return settings:match('<key>fontStyle</key>%s*<string>(.-)</string>')
    end
    equal(bat_font_style('Keyword'), 'bold', 'Bat keyword typography ' .. label)
    equal(bat_font_style('Comment'), 'italic', 'Bat comment typography ' .. label)
    local bat_preprocessor = bat:find('<string>Preprocessor</string>', 1, true) and 'Preprocessor' or 'PreProc'
    equal(bat_font_style(bat_preprocessor), 'bold', 'Bat preprocessor typography ' .. label)
    equal(bat_font_style('Markup code'), '', 'Bat markup code typography ' .. label)
  end
end

-- Generated output helpers reject path escapes and symlinks, and publish ordinary files correctly.
local gen_lib = require('gen_lib')

-- Apple Terminal stores every colour as an archived NSColor blob, so the base64
-- encoder is pinned to the RFC 4648 vectors before the profiles are read.
equal(gen_lib.base64(''), '', 'base64 of empty input')
equal(gen_lib.base64('f'), 'Zg==', 'base64 of one byte')
equal(gen_lib.base64('fo'), 'Zm8=', 'base64 of two bytes')
equal(gen_lib.base64('foo'), 'Zm9v', 'base64 of three bytes')
equal(gen_lib.base64('foob'), 'Zm9vYg==', 'base64 of four bytes')
equal(gen_lib.base64('fooba'), 'Zm9vYmE=', 'base64 of five bytes')
equal(gen_lib.base64('foobar'), 'Zm9vYmFy', 'base64 of six bytes')

local ansi_colors = require('token.terminal').colors
for _, appearance in ipairs(appearances) do
  local palette_fn = require(appearance.palette)
  for _, variant in ipairs({ 'dark', 'light' }) do
    local palette = palette_fn(variant)
    local term = ansi_colors(palette, variant == 'dark', appearance.name)
    local name = appearance.slug .. '-' .. variant
    local profile = read_text('contrib/apple-terminal/' .. name .. '.terminal')
    truthy(profile:find('<string>' .. name .. '</string>', 1, true), 'Apple Terminal profile name for ' .. name)
    truthy(profile:find('<string>Window Settings</string>', 1, true), 'Apple Terminal profile type for ' .. name)
    truthy(
      profile:find('<key>CursorType</key>\n    <integer>1</integer>', 1, true),
      'Apple Terminal cursor for ' .. name
    )
    local colors = {
      BackgroundColor = palette.bg3,
      TextColor = palette.fg0,
      TextBoldColor = palette.fg0,
      CursorColor = palette.accent,
      SelectionColor = palette.sel,
      ANSIBlackColor = term[0],
      ANSIRedColor = term[1],
      ANSIBrightWhiteColor = term[15],
    }
    for key, hex in pairs(colors) do
      local entry = '<key>' .. key .. '</key>\n    <data>' .. gen_lib.ns_color_archive(hex) .. '</data>'
      truthy(profile:find(entry, 1, true), 'Apple Terminal ' .. key .. ' for ' .. name)
    end
  end
end
equal(
  gen_lib.unexpected_paths(
    { 'contrib/expected', 'contrib/stale', 'contrib/emacs/README.md' },
    { 'contrib/expected' },
    { 'contrib/emacs/README.md' }
  ),
  { 'contrib/stale' },
  'unexpected generated output detection'
)

local temporary = vim.fn.tempname()
assert(vim.fn.mkdir(temporary, 'p') == 1)
local previous_cwd = vim.fn.getcwd()
local helper_ok, helper_error = xpcall(function()
  vim.fn.chdir(temporary)
  gen_lib.write_if_changed('nested/output', 'first', false)
  equal(gen_lib.read_file('nested/output'), 'first', 'atomic generated output content')
  equal(vim.uv.fs_stat('nested/output').mode % 512, tonumber('644', 8), 'generated output permissions')

  assert(vim.fn.mkdir('bin', 'p') == 1)
  local failing_chmod = assert(io.open('bin/chmod', 'wb'))
  assert(failing_chmod:write('#!/bin/sh\nexit 1\n'))
  assert(failing_chmod:close())
  truthy(vim.uv.fs_chmod('bin/chmod', tonumber('755', 8)), 'failed to prepare chmod failure fixture')
  local existing = assert(io.open('failure-output', 'wb'))
  assert(existing:write('original'))
  assert(existing:close())
  local original_path = vim.env.PATH
  vim.env.PATH = temporary .. '/bin:' .. original_path
  local failure_ok, failure_error = pcall(gen_lib.write_if_changed, 'failure-output', 'changed', false)
  vim.env.PATH = original_path
  equal(failure_ok, false, 'injected publication failure unexpectedly succeeded')
  truthy(tostring(failure_error):match('failed to set permissions'), 'unexpected publication failure')
  equal(gen_lib.read_file('failure-output'), 'original', 'publication failure replaced existing output')
  equal(#vim.fn.glob('.failure-output.tmp.*', false, true), 0, 'publication failure left a temporary file')

  local sentinel = assert(io.open('sentinel', 'wb'))
  assert(sentinel:write('preserved'))
  assert(sentinel:close())
  truthy(vim.uv.fs_symlink('sentinel', 'linked-output'), 'failed to create output symlink fixture')
  fails('refusing symlinked output path', function()
    gen_lib.write_if_changed('linked-output', 'changed', false)
  end)
  equal(gen_lib.read_file('sentinel'), 'preserved', 'output symlink referent changed')

  assert(vim.fn.mkdir('outside', 'p') == 1)
  truthy(vim.uv.fs_symlink('outside', 'linked-directory'), 'failed to create directory symlink fixture')
  fails('refusing symlinked output path', function()
    gen_lib.write_if_changed('linked-directory/output', 'changed', false)
  end)
  fails('safe relative path', function()
    gen_lib.write_if_changed('/tmp/token-output', 'changed', false)
  end)

  -- Cache allocation failures must stop both targets before Neovim starts.
  equal(vim.fn.writefile(vim.split(read_text('Makefile'), '\n'), 'Makefile'), 0)
  equal(vim.fn.writefile({ '#!/bin/sh', 'exit 73' }, 'bin/mktemp'), 0)
  equal(vim.fn.writefile({ '#!/bin/sh', 'touch nvim-started' }, 'bin/nvim'), 0)
  for _, command in ipairs({ 'mktemp', 'nvim' }) do
    truthy(vim.uv.fs_chmod('bin/' .. command, tonumber('755', 8)), 'failed to prepare ' .. command .. ' fixture')
  end
  for _, target in ipairs({ 'test', 'benchmark' }) do
    local result = vim
      .system({ 'make', target }, {
        env = { PATH = temporary .. '/bin:' .. original_path, MAKEFLAGS = '' },
        text = true,
      })
      :wait()
    truthy(result.code ~= 0, target .. ' ignored cache allocation failure')
    truthy(result.stderr:find('Error 73', 1, true), target .. ' did not preserve mktemp failure')
    equal(vim.uv.fs_stat('nvim-started'), nil, target .. ' started Neovim after cache allocation failure')
  end
end, debug.traceback)
vim.fn.chdir(previous_cwd)
equal(vim.fn.delete(temporary, 'rf'), 0, 'failed to remove generated-output fixtures')
if not helper_ok then
  error(helper_error, 0)
end

-- All appearances expose the same complete palette contract, with approved anchors and contrast.
local function luminance(hex)
  local channels = {}
  for _, index in ipairs({ 2, 4, 6 }) do
    local channel = tonumber(hex:sub(index, index + 1), 16) / 255
    channels[#channels + 1] = channel <= 0.04045 and channel / 12.92 or ((channel + 0.055) / 1.055) ^ 2.4
  end
  return 0.2126 * channels[1] + 0.7152 * channels[2] + 0.0722 * channels[3]
end

local function contrast(left, right)
  local a, b = luminance(left), luminance(right)
  if a < b then
    a, b = b, a
  end
  return (a + 0.05) / (b + 0.05)
end

for _, appearance in ipairs(appearances) do
  local sections = simple_toml_sections(read_text('contrib/herdr/' .. appearance.slug .. '.toml'))
  for _, variant in ipairs({ 'dark', 'light' }) do
    local p = require(appearance.palette)(variant)
    local colors = sections['theme.custom.' .. variant]
    local active = contrast(colors.accent, p.bg3)
    local inactive = contrast(colors.overlay0, p.bg3)
    local label = 'Herdr ' .. appearance.name .. ' ' .. variant
    truthy(active < contrast(p.accent, p.bg3), label .. ' softens active borders')
    truthy(inactive < contrast(p.fg3, p.bg3), label .. ' softens inactive borders')
    truthy(active > inactive * 1.5, label .. ' keeps focus clearly distinct')
    truthy(inactive > 1.3, label .. ' keeps inactive borders visible')
  end
end

-- Colors the VS Code theme sets where the VS Code default does not fit Token's surfaces.
for _, appearance in ipairs(appearances) do
  for _, variant in ipairs({ 'dark', 'light' }) do
    local p = require(appearance.palette)(variant)
    local path = 'contrib/vscode/themes/' .. appearance.slug .. '-' .. variant .. '-color-theme.json'
    local colors = vim.json.decode(read_text(path)).colors
    for _, check in ipairs({
      { 'statusBar.debuggingForeground', colors['statusBar.debuggingBackground'], 4.5 },
      { 'statusBarItem.prominentForeground', colors['statusBarItem.prominentBackground'], 4.5 },
      { 'input.placeholderForeground', colors['input.background'], 4.5 },
      { 'editor.placeholder.foreground', colors['input.background'], 4.5 },
      { 'peekViewResult.selectionForeground', colors['peekViewResult.selectionBackground'], 4.5 },
      { 'editorBracketHighlight.foreground1', p.bg3, 4.5 },
      { 'editorBracketHighlight.foreground2', p.bg3, 4.5 },
      { 'editorBracketHighlight.foreground3', p.bg3, 4.5 },
      { 'gitDecoration.addedResourceForeground', p.bg2, 4.5 },
      { 'gitDecoration.modifiedResourceForeground', p.bg2, 4.5 },
      { 'gitDecoration.deletedResourceForeground', p.bg2, 4.5 },
      { 'gitDecoration.renamedResourceForeground', p.bg2, 4.5 },
      { 'gitDecoration.conflictingResourceForeground', p.bg2, 4.5 },
      { 'gitDecoration.ignoredResourceForeground', p.bg2, 3 },
      { 'testing.iconPassed', p.bg2, 3 },
      { 'symbolIcon.classForeground', p.bg2, 3 },
      { 'mergeEditor.conflict.unhandledFocused.border', p.bg3, 3 },
      { 'mergeEditor.conflict.handledFocused.border', p.bg3, 3 },
      { 'scmGraph.foreground1', p.bg2, 3 },
      { 'scmGraph.foreground2', p.bg2, 3 },
      { 'scmGraph.foreground3', p.bg2, 3 },
      { 'scmGraph.foreground4', p.bg2, 3 },
      { 'scmGraph.foreground5', p.bg2, 3 },
      { 'scmGraph.historyItemBaseRefColor', p.bg2, 3 },
    }) do
      local key, background, minimum = unpack(check)
      local label = 'VS Code ' .. key .. ' contrast for ' .. appearance.name .. ' ' .. variant
      truthy(contrast(colors[key], background) >= minimum, label)
    end
  end
end

local palette_anchors = {
  token = {
    dark = {
      bg3 = '#262624',
      fg0 = '#c3c0b8',
      accent = '#f4906f',
      blue = '#81a5c4',
      bright_purple = '#bea5d4',
      bright_cyan = '#88c0c0',
      indent = '#323230',
      gsign_change = '#c3a753',
    },
    light = {
      bg3 = '#faf9f5',
      fg0 = '#323128',
      accent = '#863716',
      blue = '#315270',
      bright_green = '#274b24',
      indent = '#e0ddd8',
      gsign_change = '#9d6600',
    },
  },
  ['token-flint'] = {
    dark = {
      bg3 = '#272c33',
      fg0 = '#c3c8cc',
      accent = '#eb9e83',
      blue = '#88acc4',
      bright_purple = '#daa8c4',
      bright_cyan = '#99d3d3',
      indent = '#31383f',
      gsign_change = '#d0ab63',
    },
    light = {
      bg3 = '#f5f7f8',
      fg0 = '#283039',
      accent = '#902a03',
      blue = '#035378',
      bright_green = '#2f4900',
      indent = '#d6dce1',
      gsign_change = '#93681a',
    },
  },
  ['token-temper'] = {
    dark = {
      bg3 = '#272c33',
      fg0 = '#c3c8cc',
      accent = '#5cc1b3',
      accent2 = '#e7cdff',
      bright_yellow = '#f8d28a',
      bright_purple = '#c69ae7',
      bright_cyan = '#72d1c3',
      indent = '#31383f',
      gsign_change = '#d0ab63',
    },
    light = {
      bg3 = '#f5f7f8',
      fg0 = '#283039',
      accent = '#005850',
      accent2 = '#683495',
      bright_green = '#22492e',
      indent = '#d6dce1',
      gsign_change = '#93681a',
    },
  },
  ['token-ultra'] = {
    dark = {
      bg0 = '#181817',
      bg3 = '#272724',
      bg4 = '#30302c',
      fg0 = '#c5c1b8',
      accent = '#ed9574',
      blue = '#8aa5bb',
      bright_purple = '#bea5d4',
      bright_cyan = '#88c0c0',
      sel = '#3c3b36',
      match = '#4d4231',
    },
    light = {
      bg0 = '#e7e3dc',
      bg3 = '#fbf9f4',
      bg4 = '#f0ede6',
      fg0 = '#31312b',
      accent = '#893517',
      blue = '#37526a',
      orange = '#1a5a53',
      sel = '#dedbd3',
      match = '#eadab6',
    },
  },
  ['token-meridian'] = {
    dark = {
      fg0 = '#c9c0b1',
      fg1 = '#b8aea1',
      fg2 = '#a69c91',
      fg3 = '#91887d',
      comment = '#a69c91',
      accent = '#e89a49',
      blue = '#7cc1dc',
      green = '#8cbb62',
      yellow = '#c2b040',
      purple = '#c69de8',
      cyan = '#cf9c70',
      orange = '#bb97ab',
      olive = '#d9a86e',
      property = '#bb97ab',
      faded = '#8a8279',
    },
    light = {
      fg0 = '#28323a',
      fg1 = '#46535f',
      fg2 = '#6c645b',
      fg3 = '#616f7c',
      comment = '#6c645b',
      accent = '#0048b3',
      blue = '#0048b3',
      green = '#005f2f',
      cyan = '#095b62',
      purple = '#832882',
      orange = '#725264',
      olive = '#843900',
      property = '#725264',
      faded = '#827b72',
    },
  },
  -- Surfaces and tints are Melange's own values; foregrounds are fitted.
  ['token-melange'] = {
    dark = {
      bg3 = '#292522',
      bg4 = '#34302c',
      sel = '#403a36',
      diff_add = '#233524',
      diff_del_strong = '#7d2a2f',
      diag_info = '#273142',
      diag_hint = '#253333',
      -- Clear of `blue`, so ANSI 4 and 12 stay distinct.
      bright_blue = '#b3bae1',
      accent = '#cda44f',
      olive = '#ea9f63',
      blue = '#a2a9d0',
      purple = '#d59ec6',
      cyan = '#86aeb1',
      orange = '#ee907c',
    },
    light = {
      bg3 = '#f1f1f1',
      bg4 = '#e9e1db',
      sel = '#d9d3ce',
      diff_add = '#d0e9d1',
      diff_del = '#f1dedf',
      diag_info = '#e0e2e8',
      diag_hint = '#cde8e7',
      accent = '#634f00',
      olive = '#773a03',
      blue = '#3b5198',
      purple = '#843476',
      cyan = '#355b60',
      orange = '#ac0a1f',
    },
  },
}

for _, background in ipairs({ 'dark', 'light' }) do
  local classic = require('token.palette')(background)
  local meridian = require('token.palettes.meridian')(background)
  local ultra = require('token.palettes.ultra')(background)

  for _, appearance in ipairs(appearances) do
    local name = appearance.name
    local palette = require(appearance.palette)(background)
    equal(sorted_keys(palette), sorted_keys(classic), name .. ' palette keys for ' .. background)
    equal(vim.tbl_count(palette), 55, name .. ' palette key count for ' .. background)
    for key, color in pairs(palette) do
      truthy(color:match('^#%x%x%x%x%x%x$'), 'invalid ' .. name .. ' color ' .. key .. ' for ' .. background)
    end
    truthy(palette_anchors[name], name .. ' has no palette anchors')
    for key, color in pairs(palette_anchors[name][background]) do
      equal(palette[key], color, name .. ' anchor ' .. key .. ' for ' .. background)
    end

    -- The foreground ramp steps down in both variants, so muted UI text stays muted in light.
    local function on_bg(key)
      return contrast(palette[key], palette.bg3)
    end
    truthy(
      on_bg('fg1') > on_bg('fg2') and on_bg('fg2') > on_bg('fg3') and on_bg('fg3') > on_bg('faded'),
      name .. ' foreground ramp for ' .. background
    )

    -- Meridian's ANSI table reuses its normal purple and cyan for the bright slots.
    if name ~= 'token-meridian' and background == 'dark' then
      local terminal = require('token.terminal').colors(palette, true, name)
      truthy(luminance(terminal[13]) > luminance(terminal[5]), name .. ' ANSI bright purple is not brighter')
      truthy(luminance(terminal[14]) > luminance(terminal[6]), name .. ' ANSI bright cyan is not brighter')
    end

    -- ANSI 11 is a yellow of its own. Dark keeps the warm `accent2` value, except
    -- Temper, whose `accent2` is purple. Light `accent2` is too dark to read as yellow.
    local ansi = require('token.terminal').colors(palette, background == 'dark', name)
    equal(ansi[11], palette.bright_yellow, name .. ' ANSI bright yellow for ' .. background)
    -- Role slots must not collapse ANSI hues: Temper's teal accent is no bright
    -- red, and Flint's terracotta `purple` is no magenta.
    if name == 'token-temper' then
      equal(ansi[9], palette.red, name .. ' ANSI bright red for ' .. background)
    elseif name == 'token-flint' then
      equal(ansi[5], palette.property, name .. ' ANSI magenta for ' .. background)
    end
    if background == 'dark' and name ~= 'token-temper' then
      equal(palette.bright_yellow, palette.accent2, name .. ' dark bright yellow changed')
    else
      truthy(palette.bright_yellow ~= palette.accent2, name .. ' bright yellow equals accent2 for ' .. background)
      truthy(palette.bright_yellow ~= palette.olive, name .. ' bright yellow equals olive for ' .. background)
    end
  end

  for index = 0, 5 do
    local key = 'bg' .. index
    equal(meridian[key], ultra[key], 'Meridian preserved Ultra ' .. key .. ' for ' .. background)
  end
  for _, key in ipairs({
    'diff_add',
    'diff_del',
    'diff_add_inline',
    'diff_del_inline',
    'diff_add_strong',
    'diff_del_strong',
    'diff_change',
    'diff_text',
    'diag_error',
    'diag_warn',
    'diag_info',
    'diag_hint',
    'sel',
    'match',
    'red',
  }) do
    equal(meridian[key], ultra[key], 'Meridian preserved Ultra state color ' .. key .. ' for ' .. background)
  end
  if background == 'light' then
    equal(meridian.yellow, ultra.yellow, 'Meridian preserved Ultra light yellow')
  end

  local meridian_roles = require('token.appearance').roles('token-meridian', meridian, background == 'dark')
  equal(meridian_roles.syntax.special.fg, meridian.purple, 'Meridian special role for ' .. background)
  local ultra_roles = require('token.appearance').roles('token-ultra', ultra, background == 'dark')
  equal(ultra_roles.syntax.special.fg, ultra.purple, 'Ultra special role for ' .. background)
end

-- Every colorscheme entry point selects its appearance while background selects the variant.
token.setup()
for _, appearance in ipairs(appearances) do
  local colorscheme = appearance.name
  for _, background in ipairs({ 'dark', 'light' }) do
    vim.o.background = background
    vim.cmd.colorscheme(colorscheme)
    local palette = require('token.theme').palette(background, colorscheme)
    local purple = tonumber(palette.purple:sub(2), 16)
    equal(vim.g.colors_name, colorscheme, 'colors_name for ' .. colorscheme .. ' ' .. background)
    equal(
      hl('Normal').bg,
      tonumber(palette.bg3:sub(2), 16),
      'Normal background for ' .. colorscheme .. ' ' .. background
    )
    equal(hl('Special').fg, purple, 'Special color for ' .. colorscheme .. ' ' .. background)
    equal(hl('SpecialChar').fg, purple, 'SpecialChar color for ' .. colorscheme .. ' ' .. background)
    truthy(hl('Special').fg ~= hl('String').fg, 'Special matches String for ' .. colorscheme .. ' ' .. background)
    truthy(
      hl('SpecialChar').fg ~= hl('String').fg,
      'SpecialChar matches String for ' .. colorscheme .. ' ' .. background
    )
  end
end
fails('unknown internal colorscheme name', function()
  token.load('unknown')
end)

-- Active Markview configuration groups resolve for every appearance and variant.
local markview_links = {
  { 'MarkviewIcon3Fg', 'MarkviewPalette3Fg' },
  { 'MarkviewSpecial', 'Special' },
  { 'MarkviewComment', 'Comment' },
}
token.setup({ plugins = { markview = true } })
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    for _, group in ipairs(markview_links) do
      equal(
        vim.api.nvim_get_hl(0, { name = group[1], link = true }).link,
        group[2],
        'Markview link for ' .. group[1] .. ' in ' .. appearance.name .. ' ' .. background
      )
      truthy(not vim.tbl_isempty(hl(group[1])), 'empty Markview group ' .. group[1])
    end
    -- Markview derives palette N from heading N, so icons and palettes follow the heading cycle.
    for level = 1, 6 do
      local heading = hl('MarkviewHeading' .. level).fg
      local label = ' follows heading ' .. level .. ' in ' .. appearance.name .. ' ' .. background
      equal(hl('MarkviewPalette' .. level .. 'Fg').fg, heading, 'Markview palette' .. label)
      equal(hl('MarkviewPalette' .. level .. 'Sign').fg, heading, 'Markview palette sign' .. label)
      equal(hl('MarkviewPalette' .. level).fg, heading, 'Markview palette block' .. label)
      equal(hl('MarkviewIcon' .. level).fg, heading, 'Markview icon' .. label)
    end
  end
end

-- Inline code in both markdown plugins uses the same foreground as treesitter raw text.
token.setup({ plugins = { markview = true, render_markdown = true } })
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    for _, group in ipairs({ 'MarkviewInlineCode', 'RenderMarkdownCodeInline' }) do
      equal(
        hl(group).fg,
        hl('@markup.raw').fg,
        group .. ' follows @markup.raw in ' .. appearance.name .. ' ' .. background
      )
    end
  end
end

-- Snacks picker chrome shares the body background while the preview keeps the float surface.
token.setup({ plugins = { snacks = true, render_markdown = true } })
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    for _, pair in ipairs({
      { 'SnacksPickerBorder', 'SnacksPickerList' },
      { 'SnacksPickerTitle', 'SnacksPickerInput' },
      { 'SnacksPickerPreviewBorder', 'SnacksPickerPreview' },
    }) do
      truthy(hl(pair[1]).bg, pair[1] .. ' has no background in ' .. appearance.name .. ' ' .. background)
      equal(hl(pair[1]).bg, hl(pair[2]).bg, pair[1] .. ' background in ' .. appearance.name .. ' ' .. background)
    end
    equal(
      hl('RenderMarkdownMath'),
      hl('@markup.math'),
      'RenderMarkdownMath in ' .. appearance.name .. ' ' .. background
    )
  end
end

-- mini.statuscolumn keeps native gutter links and dims inactive gutters for every appearance and variant.
local mini_statuscolumn_links = {
  { 'MiniStatuscolumnDimCursor', 'MiniStatuscolumnDim' },
  { 'MiniStatuscolumnSep', 'LineNr' },
  { 'MiniStatuscolumnSepCursor', 'CursorLineNr' },
}
token.setup({ plugins = { mini = true } })
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    for _, group in ipairs(mini_statuscolumn_links) do
      equal(
        vim.api.nvim_get_hl(0, { name = group[1], link = true }).link,
        group[2],
        'mini.statuscolumn link for ' .. group[1] .. ' in ' .. appearance.name .. ' ' .. background
      )
    end
    local palette = require(appearance.palette)(background)
    equal(
      hl('MiniStatuscolumnDim'),
      { fg = tonumber(palette.indent:sub(2), 16), bg = tonumber(palette.bg2:sub(2), 16) },
      'mini.statuscolumn dim color in ' .. appearance.name .. ' ' .. background
    )
  end
end

-- Shared typography covers every appearance while preserving each appearance's semantic colors.
token.setup()
local runtime_roles = {
  { '@keyword', 'control', 'control' },
  { 'Debug', 'control' },
  { 'StorageClass', 'control' },
  { '@comment', 'comment', 'comment' },
  { '@string.documentation', 'comment' },
  { '@markup.quote', 'comment' },
  { '@markup.link', 'link', 'link' },
  { '@markup.heading', 'heading', 'heading' },
  { '@function', 'definition', 'definition' },
  { '@function.method', 'definition' },
  { '@type.definition', 'definition' },
  { '@function.call', 'regular', 'call' },
  { '@function.method.call', 'regular' },
  { '@function.css', 'regular', 'call' },
  { '@function.apex', 'regular', 'call' },
  { '@function.heex', 'regular', 'call' },
  { '@function.helm', 'regular', 'call' },
  { '@function.nickel', 'regular', 'call' },
  { '@function.styled', 'regular', 'call' },
  { '@function.terraform', 'regular', 'call' },
  { '@lsp.type.function', 'regular' },
  { '@lsp.type.method', 'regular' },
  { '@type', 'regular', 'type' },
  { '@function.builtin', 'regular', 'builtin' },
  { '@property', 'regular', 'property' },
  { '@string', 'regular', 'string' },
  { '@constant', 'regular', 'literal' },
  { '@number', 'regular', 'number' },
  { '@boolean', 'regular', 'number' },
  { 'Boolean', 'regular', 'number' },
  { 'Special', 'regular' },
  { 'SpecialChar', 'regular' },
  { '@lsp.typemod.typeParameter.declaration', 'regular' },
  { '@lsp.mod.declaration', 'regular' },
  { '@lsp.mod.definition', 'regular' },
  { '@lsp.mod.modification', 'regular' },
  { '@lsp.mod.defaultLibrary', 'regular' },
}
-- Typography and the LSP links each declare the definition token types, so
-- compare the two lists and check every group they produce.
local typography_definitions, lsp_definitions = {}, {}
for _, selector in ipairs(typography.vscode_exact_selectors()) do
  if typography.role('vscode', selector) == 'definition' then
    typography_definitions[selector] = true
  end
end
for name in pairs(require('token.groups.lsp')({})) do
  local selector = name:match('^@lsp%.typemod%.([^.]+%.declaration)$')
    or name:match('^@lsp%.typemod%.([^.]+%.definition)$')
  if selector then
    lsp_definitions[selector] = true
    runtime_roles[#runtime_roles + 1] = { name, 'definition' }
  end
end
equal(sorted_keys(lsp_definitions), sorted_keys(typography_definitions), 'LSP definition token types')
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    local palette = require(appearance.palette)(background)
    local expected = expected_semantic_colors(appearance, palette, background)
    for _, runtime_role in ipairs(runtime_roles) do
      local name, role, color = unpack(runtime_role)
      local group = hl(name)
      if color then
        equal(
          group.fg,
          tonumber(expected[color]:sub(2), 16),
          name .. ' foreground for ' .. appearance.name .. ' ' .. background
        )
      end
      for attribute, enabled in pairs(typography.attributes(role)) do
        equal(group[attribute], enabled or nil, name .. ' typography for ' .. appearance.name .. ' ' .. background)
      end
    end
    truthy(hl('@markup.strong').bold, 'markup strong missing')
    truthy(hl('@markup.italic').italic, 'markup emphasis missing')
    truthy(hl('@lsp.mod.deprecated').strikethrough, 'deprecated state missing')
    truthy(hl('@lsp.mod.async').italic, 'async state missing')
    truthy(hl('@lsp.mod.static').italic, 'static state missing')
    truthy(hl('@lsp.mod.abstract').italic, 'abstract state missing')
  end
end

-- User styles override shared defaults, including regular roles and LSP declarations.
token.setup({
  styles = {
    comments = { italic = false },
    functions = { bold = true },
    keywords = { bold = false },
    types = { italic = true },
  },
})
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    equal(
      hl('@comment').italic,
      nil,
      'user style did not suppress comment italic for ' .. appearance.name .. ' ' .. background
    )
    equal(
      hl('@keyword').bold,
      nil,
      'user style did not suppress control bold for ' .. appearance.name .. ' ' .. background
    )
    truthy(
      hl('@function').bold,
      'user style did not restore function bold for ' .. appearance.name .. ' ' .. background
    )
    truthy(hl('@type').italic, 'user style did not restore type italic for ' .. appearance.name .. ' ' .. background)
    if appearance.name ~= 'token' then
      for _, modifier in ipairs({ 'declaration', 'definition' }) do
        truthy(
          hl('@lsp.typemod.function.' .. modifier).bold,
          'user style did not restore LSP function bold for ' .. appearance.name .. ' ' .. modifier .. ' ' .. background
        )
        truthy(
          hl('@lsp.typemod.type.' .. modifier).italic,
          'user style did not restore LSP type italic for ' .. appearance.name .. ' ' .. modifier .. ' ' .. background
        )
      end
    end
  end
end

local style_reach = {
  functions = { underline = true },
  types = { underline = true },
  variables = { italic = true },
  properties = { italic = false, bold = true },
  booleans = { strikethrough = true },
  strings = { undercurl = true },
}
token.setup({ styles = style_reach })
for _, appearance in ipairs(appearances) do
  -- Only appearances with a role profile style every LSP definition group.
  if appearance.roles then
    for _, background in ipairs({ 'dark', 'light' }) do
      load_theme(background, appearance.name)
      local label = appearance.name .. ' ' .. background
      truthy(hl('@function').underline, 'user style did not add function underline for ' .. label)
      truthy(hl('@lsp.type.function').underline, 'user style did not reach LSP function references for ' .. label)
      for _, token_type in ipairs({
        'function',
        'method',
        'type',
        'class',
        'enum',
        'interface',
        'struct',
        'typeParameter',
      }) do
        for _, modifier in ipairs({ 'declaration', 'definition' }) do
          local name = '@lsp.typemod.' .. token_type .. '.' .. modifier
          truthy(hl(name).underline, 'user style did not reach LSP definition role ' .. name .. ' for ' .. label)
        end
      end
    end
  end
end

-- Typography preserves same-role links so later target overrides continue to propagate.
token.setup({
  highlights = {
    all = {
      Function = { fg = '#112233', bold = false, italic = false, underline = false },
    },
  },
  on_highlights = function(groups)
    groups.Comment = { fg = '#445566', bold = false, italic = true, underline = false }
  end,
})
load_theme('dark', 'token')
equal(vim.api.nvim_get_hl(0, { name = '@function.call', link = true }).link, 'Function', 'call alias lost its link')
equal(vim.api.nvim_get_hl(0, { name = '@comment', link = true }).link, 'Comment', 'comment alias lost its link')
equal(hl('@function.call').fg, tonumber('112233', 16), 'call alias ignored target override')
equal(hl('@comment').fg, tonumber('445566', 16), 'comment alias ignored callback override')
equal(hl('@function.call').bold, nil, 'call alias regular typography changed')
equal(hl('@function').bold, true, 'definition typography changed')
truthy(hl('@comment').italic, 'comment alias typography changed')

-- Shared user customization follows the appearance overlay and receives the active colorscheme.
local callback_colorscheme
token.setup({
  styles = { functions = { underline = true } },
  highlights = { all = { ['@function'] = { fg = '#112233' } } },
  on_colors = function(_, _, colorscheme)
    callback_colorscheme = 'colors:' .. colorscheme
  end,
  on_highlights = function(groups, _, _, colorscheme)
    callback_colorscheme = callback_colorscheme .. ',highlights:' .. colorscheme
    groups.TokenAppearanceCallback = { bold = true }
  end,
})
load_theme('dark', 'token-flint')
equal(callback_colorscheme, 'colors:token-flint,highlights:token-flint', 'callback colorscheme arguments')
equal(hl('@function').fg, tonumber('112233', 16), 'user highlight did not replace Flint profile')
equal(hl('@function').bold, nil, 'user highlight did not completely replace Flint profile')
truthy(hl('TokenAppearanceCallback').bold, 'Flint callback highlight missing')

token.setup({
  colors = { all = { accent = '#445566' } },
  highlights = { all = { ['@function'] = { fg = '#112233' } } },
  on_colors = function(colors, _, colorscheme)
    callback_colorscheme = 'colors:' .. colorscheme
    colors.accent2 = '#665544'
  end,
  on_highlights = function(groups, colors, _, colorscheme)
    callback_colorscheme = callback_colorscheme .. ',highlights:' .. colorscheme
    groups.TokenAppearanceCallback = { fg = colors.accent2 }
  end,
})
load_theme('dark', 'token-temper')
equal(callback_colorscheme, 'colors:token-temper,highlights:token-temper', 'Temper callback colorscheme arguments')
equal(hl('@function.call').fg, tonumber('445566', 16), 'user color did not override Temper profile')
equal(hl('@function').fg, tonumber('112233', 16), 'user highlight did not replace Temper profile')
equal(hl('@function').bold, nil, 'user highlight did not completely replace Temper profile')
equal(hl('TokenAppearanceCallback').fg, tonumber('665544', 16), 'Temper callback highlight missing')

token.setup({
  colors = { all = { accent = '#445566' } },
  highlights = { all = { ['@function'] = { fg = '#112233' } } },
  on_colors = function(colors, _, colorscheme)
    callback_colorscheme = 'colors:' .. colorscheme
    colors.orange = '#337766'
  end,
  on_highlights = function(groups, colors, _, colorscheme)
    callback_colorscheme = callback_colorscheme .. ',highlights:' .. colorscheme
    groups.TokenAppearanceCallback = { fg = colors.orange }
  end,
})
load_theme('dark', 'token-ultra')
equal(callback_colorscheme, 'colors:token-ultra,highlights:token-ultra', 'Ultra callback colorscheme arguments')
equal(hl('@function.call').fg, tonumber('445566', 16), 'user color did not override Ultra definition role')
equal(hl('@string').fg, tonumber('337766', 16), 'on_colors did not update Ultra literal role')
equal(hl('@function').fg, tonumber('112233', 16), 'user highlight did not replace Ultra profile')
equal(hl('@function').bold, nil, 'user highlight did not completely replace Ultra profile')
equal(hl('TokenAppearanceCallback').fg, tonumber('337766', 16), 'Ultra callback highlight missing')

-- Defaults are core-only.
token.setup()
load_theme()
equal(loaded('gitsigns'), false, 'gitsigns loaded by default')
equal(loaded('snacks'), false, 'snacks loaded by default')
equal(loaded('telescope'), false, 'telescope loaded by default')
equal(loaded('sidekick'), false, 'sidekick loaded by default')

-- Provider extensions inherit semantic styling without leaking into other filetypes.
local provider_links = {
  ['@lsp.type.selfParameter.python'] = '@variable.parameter.builtin',
  ['@lsp.type.clsParameter.python'] = '@variable.parameter.builtin',
  ['@lsp.type.table.toml'] = '@property',
  ['@lsp.type.key.toml'] = '@property',
  ['@lsp.type.boolean.toml'] = '@boolean',
  ['@lsp.type.offsetDateTime.toml'] = '@string.special',
  ['@lsp.type.localDateTime.toml'] = '@string.special',
  ['@lsp.type.localDate.toml'] = '@string.special',
  ['@lsp.type.localTime.toml'] = '@string.special',
  ['@lsp.typemod.variable.readonly.lua'] = '@variable',
}
-- Modifier links, for every filetype unless the name carries one.
local modifier_links = {
  ['@lsp.typemod.parameter.selfParameter'] = '@variable.parameter.builtin',
  ['@lsp.typemod.function.defaultLibrary'] = '@function.builtin',
  ['@lsp.typemod.method.defaultLibrary'] = '@function.builtin',
  ['@lsp.typemod.class.defaultLibrary'] = '@type.builtin',
  ['@lsp.typemod.struct.defaultLibrary'] = '@type.builtin',
  ['@lsp.typemod.interface.defaultLibrary'] = '@type.builtin',
  ['@lsp.typemod.type.defaultLibrary'] = '@type.builtin',
  ['@lsp.typemod.enum.defaultLibrary'] = '@type.builtin',
  ['@lsp.typemod.enumMember.defaultLibrary'] = '@constant.builtin',
  ['@lsp.typemod.variable.defaultLibrary'] = '@variable.builtin',
  ['@lsp.typemod.variable.defaultLibrary.go'] = '@constant.builtin',
  ['@lsp.type.formatSpecifier'] = '@string.escape',
  ['@lsp.typemod.parameter.readonly'] = '@variable.parameter',
  ['@lsp.typemod.property.readonly'] = '@property',
  ['@lsp.typemod.variable.readonly.javascript'] = '@variable',
  ['@lsp.typemod.variable.readonly.javascriptreact'] = '@variable',
  ['@lsp.typemod.variable.readonly.typescript'] = '@variable',
  ['@lsp.typemod.variable.readonly.typescriptreact'] = '@variable',
  ['@lsp.typemod.keyword.readonly.lua'] = '@constant.builtin',
  ['@lsp.typemod.keyword.operator.logical'] = '@keyword.operator',
}
local provider_styles = {
  ['@variable'] = { italic = true },
  ['@variable.parameter.builtin'] = { italic = true },
  ['@property'] = { italic = false, bold = true },
  ['@boolean'] = { strikethrough = true },
  ['@string.special'] = { undercurl = true },
}
for _, styled in ipairs({ false, true }) do
  token.setup(styled and { styles = style_reach } or {})
  for _, appearance in ipairs(appearances) do
    for _, background in ipairs({ 'dark', 'light' }) do
      load_theme(background, appearance.name)
      local _, groups = require('token.theme').build(background, appearance.name)
      for name, target in pairs(provider_links) do
        local label = name .. ' in ' .. appearance.name .. ' ' .. background
        equal(groups[name], { link = target }, label .. ' direct link')
        truthy(not vim.tbl_isempty(hl(name)), label .. ' empty styling')
        equal(hl(name), hl(target), label .. ' semantic styling')
        if styled then
          for attribute, enabled in pairs(provider_styles[target]) do
            equal(hl(name)[attribute], enabled or nil, label .. ' user style ' .. attribute)
          end
        end
        local unqualified = name:gsub('%.[^.]+$', '')
        equal(groups[unqualified], nil, label .. ' unqualified definition')
        if not name:match('%.lua$') then
          equal(groups[unqualified .. '.lua'], nil, label .. ' leaked filetype definition')
        end
      end
      for name, target in pairs(modifier_links) do
        local label = name .. ' in ' .. appearance.name .. ' ' .. background
        equal(groups[name], { link = target }, label .. ' direct link')
        equal(hl(name), hl(target), label .. ' semantic styling')
      end
      for name in pairs(groups) do
        for _, modifier in ipairs({ 'builtin', 'classMember', 'parameter', 'global' }) do
          truthy(
            not name:match('^@lsp%.mod%.' .. modifier .. '$')
              and not name:match('^@lsp%.mod%.' .. modifier .. '%.')
              and not name:match('^@lsp%.typemod%.[^.]+%.' .. modifier .. '$')
              and not name:match('^@lsp%.typemod%.[^.]+%.' .. modifier .. '%.'),
            'neutral modifier defined: ' .. name
          )
        end
      end
    end
  end
end

-- Targets, direct overrides, callbacks, and gates retain their existing precedence.
for _, mode in ipairs({ 'target', 'alias', 'callback', 'gated', 'gated-target' }) do
  local overrides = {}
  for name, target in pairs(provider_links) do
    overrides[target] = { fg = '#123456', italic = true }
    if mode ~= 'target' and mode ~= 'gated-target' then
      overrides[name] = { fg = '#654321', bold = true }
    end
  end
  token.setup({
    styles = style_reach,
    highlights = { all = overrides },
    on_highlights = (mode == 'callback' or mode == 'gated') and function(groups)
      for name in pairs(provider_links) do
        groups[name] = { fg = '#abcdef', bold = true, italic = true, underline = true }
      end
    end or nil,
    attributes = (mode == 'gated' or mode == 'gated-target') and { bold = false, italic = false, underline = false }
      or {},
  })
  for _, appearance in ipairs(appearances) do
    for _, background in ipairs({ 'dark', 'light' }) do
      load_theme(background, appearance.name)
      for name in pairs(provider_links) do
        local expected = mode == 'target' and { fg = tonumber('123456', 16), italic = true }
          or mode == 'alias' and { fg = tonumber('654321', 16), bold = true }
          or mode == 'callback' and { fg = tonumber('abcdef', 16), bold = true, italic = true, underline = true }
          or mode == 'gated-target' and { fg = tonumber('123456', 16) }
          or { fg = tonumber('abcdef', 16) }
        if mode == 'target' then
          expected.cterm = { italic = true }
        elseif mode == 'alias' then
          expected.cterm = { bold = true }
        elseif mode == 'callback' then
          expected.cterm = { bold = true, italic = true, underline = true }
        end
        equal(hl(name), expected, mode .. ' precedence for ' .. name .. ' in ' .. appearance.name .. ' ' .. background)
      end
    end
  end
end
token.setup({})
load_theme()

-- Sidekick preserves upstream semantic links across every appearance and variant.
local sidekick_links = {
  SidekickDiffContext = 'DiffChange',
  SidekickDiffAdd = 'DiffText',
  SidekickDiffDelete = 'DiffDelete',
  SidekickSign = 'Special',
  SidekickChat = 'NormalFloat',
  SidekickCliMissing = 'DiagnosticError',
  SidekickCliAttached = 'Special',
  SidekickCliStarted = 'DiagnosticWarn',
  SidekickCliInstalled = 'DiagnosticOk',
  SidekickCliUnavailable = 'DiagnosticError',
  SidekickLocDelim = 'Delimiter',
  SidekickLocFile = '@markup.link',
  SidekickLocNum = '@attribute',
  SidekickLocRow = 'SidekickLocDelim',
  SidekickLocCol = 'SidekickLocDelim',
}
for name in pairs(sidekick_links) do
  equal(hl(name), {}, name .. ' defined by default')
end
for _, plugins in ipairs({ { sidekick = true }, { all = true } }) do
  token.setup({ plugins = plugins })
  for _, appearance in ipairs(appearances) do
    for _, background in ipairs({ 'dark', 'light' }) do
      load_theme(background, appearance.name)
      truthy(loaded('sidekick'), 'Sidekick selection missing')
      for name, target in pairs(sidekick_links) do
        local label = name .. ' in ' .. appearance.name .. ' ' .. background
        equal(vim.api.nvim_get_hl(0, { name = name, link = true }).link, target, label .. ' link')
        truthy(not vim.tbl_isempty(hl(name)), label .. ' resolves to an empty group')
        equal(hl(name), hl(target), label .. ' resolved attributes')
      end
    end
  end
end
for _, plugins in ipairs({ { all = true, sidekick = false }, { sidekick = false } }) do
  token.setup({ plugins = { sidekick = true } })
  load_theme()
  token.setup({ plugins = plugins })
  load_theme()
  equal(loaded('sidekick'), false, 'disabled Sidekick module retained after reload')
  for name in pairs(sidekick_links) do
    equal(hl(name), {}, name .. ' retained after disabling Sidekick')
  end
end
token.setup({ plugins = { sidekick = true }, transparent = true })
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    equal(hl('SidekickChat'), hl('NormalFloat'), 'transparent SidekickChat follows NormalFloat')
    equal(hl('SidekickChat').bg, nil, 'transparent SidekickChat retains a background')
  end
end
token.setup({
  plugins = { sidekick = true },
  highlights = { all = { SidekickDiffAdd = { fg = '#112233', bold = true } } },
})
load_theme()
equal(hl('SidekickDiffAdd').fg, tonumber('112233', 16), 'user Sidekick foreground override lost')
equal(hl('SidekickDiffAdd').bold, true, 'user Sidekick bold override lost')
equal(hl('SidekickDiffAdd').bg, nil, 'user Sidekick override retained diff background')
equal(
  vim.api.nvim_get_hl(0, { name = 'SidekickDiffAdd', link = true }).link,
  nil,
  'user Sidekick override retained link'
)

-- Individual selection, all, explicit exclusion, and shrinking reloads.
token.setup({ plugins = { telescope = true } })
load_theme()
truthy(loaded('telescope'), 'telescope opt-in missing')
equal(loaded('gitsigns'), false, 'unselected gitsigns integration loaded')
token.setup({ plugins = { all = true, telescope = false } })
load_theme()
truthy(loaded('blink'), 'plugins.all did not load blink')
equal(loaded('telescope'), false, 'explicit exclusion lost')
token.setup({ plugins = { gitsigns = false, snacks = false } })
load_theme()
equal(loaded('blink'), false, 'larger-to-smaller reload retained blink')
equal(loaded('gitsigns'), false, 'explicit default exclusion lost')

fails('unknown top%-level option', function()
  token.setup({ typo = true })
end)
fails('unknown style option', function()
  token.setup({ styles = { magic = {} } })
end)
fails('unknown plugin option', function()
  token.setup({ plugins = { gitigns = true } })
end)
fails('must be a boolean', function()
  token.setup({ transparent = 'yes' })
end)
fails('setup options must be a table', function()
  token.setup(false)
end)
fails('#RRGGBB', function()
  token.setup({ colors = { dark = { fg0 = 'red' } } })
  load_theme()
end)
fails('palette color 1 must be a #RRGGBB value', function()
  token.setup({ colors = { all = { [1] = '#abcdef' } } })
end)

-- Variant precedence, callback order, complete highlight replacement, and reset semantics.
local order = {}
token.setup({
  colors = { all = { accent = '#111111' }, dark = { accent = '#222222' }, light = { accent = '#333333' } },
  highlights = { all = { TokenTest = { fg = '#444444', bold = true } }, dark = { TokenTest = { fg = '#555555' } } },
  on_colors = function(colors, background)
    order[#order + 1] = 'colors:' .. background .. ':' .. colors.accent
    colors.accent = '#666666'
  end,
  on_highlights = function(groups, colors, background)
    order[#order + 1] = 'highlights:' .. background .. ':' .. colors.accent
    groups.TokenCallback = { fg = colors.accent, italic = true }
  end,
})
load_theme('dark')
equal(order, { 'colors:dark:#222222', 'highlights:dark:#666666' }, 'callback order')
equal(hl('TokenTest').bold, nil, 'variant highlight did not completely replace all highlight')
equal(hl('TokenCallback').fg, tonumber('666666', 16), 'callback highlight color')
token.setup()
equal(require('token.config').get().colors.all.accent, nil, 'setup did not reset defaults')

-- All semantic categories accept attributes; specific categories win overlap.
local styles = {}
for _, name in ipairs({
  'booleans',
  'comments',
  'conditionals',
  'constants',
  'functions',
  'keywords',
  'loops',
  'numbers',
  'operators',
  'preprocessor',
  'properties',
  'strings',
  'types',
  'variables',
}) do
  styles[name] = { underline = true }
end
styles.keywords = { italic = true, underline = true }
styles.conditionals = { italic = false, bold = true, underline = true }
styles.constants = { italic = true, underline = true }
styles.booleans = { italic = false, bold = true, underline = true }
styles.variables = { italic = true, underline = true }
styles.properties = { italic = false, bold = true, underline = true }
token.setup({ styles = styles })
load_theme()
for _, name in ipairs({
  'Boolean',
  'Comment',
  'Conditional',
  'Constant',
  'Function',
  'Repeat',
  'Number',
  'Operator',
  'PreProc',
  '@property',
  'String',
  'Type',
  '@variable',
}) do
  truthy(hl(name).underline, 'semantic style missing for ' .. name)
end
for _, name in ipairs({
  '@comment.error',
  '@comment.todo',
  '@string.documentation',
  '@string.regexp',
  '@string.special.url',
  '@function.macro',
  '@keyword.coroutine',
  '@keyword.modifier',
  '@constructor',
}) do
  truthy(hl(name).underline, 'specialized semantic style missing for ' .. name)
end
truthy(hl('Conditional').bold and not hl('Conditional').italic, 'conditional precedence')
truthy(hl('@keyword.conditional').bold and not hl('@keyword.conditional').italic, 'capture conditional precedence')
truthy(hl('Boolean').bold and not hl('Boolean').italic, 'boolean precedence')
truthy(hl('@constant.builtin').bold and not hl('@constant.builtin').italic, 'capture boolean precedence')
truthy(hl('@property').bold and not hl('@property').italic, 'property precedence')

-- Absolute gates apply after user callbacks.
token.setup({
  attributes = { bold = false, italic = false, underline = false, undercurl = false, strikethrough = false },
  highlights = {
    all = {
      TokenGated = { bold = true, italic = true, underline = true, undercurl = true, strikethrough = true },
      TokenGatedLink = { link = 'Bold' },
      TokenCtermGated = { cterm = { bold = true } },
      TokenExternalLink = { link = 'UserDefinedTarget' },
    },
  },
  plugins = { markview = true },
})
for _, appearance in ipairs(appearances) do
  load_theme('dark', appearance.name)
  local label = ' for ' .. appearance.name
  local gated = hl('TokenGated')
  for _, attribute in ipairs({ 'bold', 'italic', 'underline', 'undercurl', 'strikethrough' }) do
    equal(gated[attribute], nil, 'attribute gate failed for ' .. attribute .. label)
  end
  equal(hl('@keyword').bold, nil, 'bold gate did not suppress control bold' .. label)
  equal(hl('@comment').italic, nil, 'italic gate did not suppress comment italic' .. label)
  equal(hl('@markup.link').underline, nil, 'underline gate did not remove link underline' .. label)
  equal(hl('@lsp.mod.deprecated').strikethrough, nil, 'strikethrough gate did not remove deprecation' .. label)
  equal(hl('DiagnosticUnderlineError').undercurl, nil, 'undercurl gate did not remove diagnostic' .. label)
end
equal(hl('TokenGatedLink').bold, nil, 'attribute gate did not resolve a user link')
equal(hl('TokenCtermGated').cterm, nil, 'attribute gate did not disable a cterm attribute')
equal(
  vim.api.nvim_get_hl(0, { name = 'TokenExternalLink', link = true }).link,
  'UserDefinedTarget',
  'attribute gate erased an external user link'
)
equal(
  vim.api.nvim_get_hl(0, { name = 'MarkviewHyperlink', link = true }).link,
  '@markup.link.label.markdown_inline',
  'attribute gate erased a Markview link'
)
equal(hl('MarkviewGradient10'), hl('MarkviewGradient9'), 'Markview gradient endpoint is missing')
equal(
  require('token.config').get().highlights.all.TokenCtermGated.cterm.bold,
  true,
  'final highlight transforms mutated stored overrides'
)

-- Dimming and transparency cover core/plugin inactive surfaces but preserve semantic backgrounds.
token.setup({ transparent = true, dim_inactive = true, plugins = { trouble = true } })
load_theme()
equal(hl('Normal').bg, nil, 'Normal is not transparent')
equal(hl('NormalNC').bg, nil, 'NormalNC is not transparent')
equal(
  hl('NormalNC').fg,
  tonumber(require('token.theme').palette('dark').fg1:sub(2), 16),
  'NormalNC is not dimmed with fg1'
)
equal(hl('TroubleNormalNC').bg, nil, 'plugin NormalNC is not transparent')
truthy(hl('Visual').bg, 'Visual semantic background was cleared')
truthy(hl('DiffAdd').bg, 'Diff semantic background was cleared')
for _, appearance in ipairs(appearances) do
  local theme = require('lualine.themes.' .. appearance.name)
  local label = appearance.display_name .. ' Lualine'
  equal(theme.normal.b.bg, 'NONE', label .. ' base is not transparent')
  equal(theme.inactive.a.bg, 'NONE', label .. ' inactive section is not transparent')
  equal(
    theme.inactive.a.fg,
    require('token.theme').palette('dark', appearance.name).fg3,
    label .. ' inactive text is not muted'
  )
end
local ultra_lualine = require('lualine.themes.token-ultra')
local ultra_palette = require('token.theme').palette('dark', 'token-ultra')
equal(ultra_lualine.normal.a.bg, ultra_palette.fg2, 'Ultra Lualine normal mode color')
equal(ultra_lualine.insert.a.bg, ultra_palette.green, 'Ultra Lualine insert mode color')
equal(ultra_lualine.visual.a.bg, ultra_palette.blue, 'Ultra Lualine visual mode color')
equal(ultra_lualine.replace.a.bg, ultra_palette.red, 'Ultra Lualine replace mode color')
equal(ultra_lualine.command.a.bg, ultra_palette.yellow, 'Ultra Lualine command mode color')
equal(ultra_lualine.terminal.a.bg, ultra_palette.cyan, 'Ultra Lualine terminal mode color')

local ultra_terminal = require('token.terminal').colors(ultra_palette, true, 'token-ultra')
equal(ultra_terminal, {
  [0] = ultra_palette.bg1,
  [1] = ultra_palette.red,
  [2] = ultra_palette.green,
  [3] = ultra_palette.yellow,
  [4] = ultra_palette.blue,
  [5] = ultra_palette.purple,
  [6] = ultra_palette.cyan,
  [7] = ultra_palette.fg1,
  [8] = ultra_palette.fg3,
  [9] = ultra_palette.accent,
  [10] = ultra_palette.bright_green,
  [11] = ultra_palette.bright_yellow,
  [12] = ultra_palette.bright_blue,
  [13] = ultra_palette.bright_purple,
  [14] = ultra_palette.bright_cyan,
  [15] = ultra_palette.fg0,
}, 'Ultra ANSI dark roles')
equal(
  require('token.terminal').colors(ultra_palette, true),
  ultra_terminal,
  'two-argument terminal compatibility changed'
)

load_theme('light', 'token-ultra')
local ultra_light_lualine = require('lualine.themes.token-ultra')
local ultra_light_palette = require('token.theme').palette('light', 'token-ultra')
equal(ultra_light_lualine.normal.a.bg, ultra_light_palette.fg2, 'Ultra light Lualine normal mode color')
equal(ultra_light_lualine.insert.a.bg, ultra_light_palette.green, 'Ultra light Lualine insert mode color')
equal(ultra_light_lualine.visual.a.bg, ultra_light_palette.blue, 'Ultra light Lualine visual mode color')
equal(ultra_light_lualine.replace.a.bg, ultra_light_palette.red, 'Ultra light Lualine replace mode color')
equal(ultra_light_lualine.command.a.bg, ultra_light_palette.yellow, 'Ultra light Lualine command mode color')
equal(ultra_light_lualine.terminal.a.bg, ultra_light_palette.cyan, 'Ultra light Lualine terminal mode color')
equal(ultra_light_lualine.inactive.a.fg, ultra_light_palette.fg3, 'Ultra light Lualine inactive mode color')
equal(require('token.terminal').colors(ultra_light_palette, false, 'token-ultra'), {
  [0] = ultra_light_palette.fg0,
  [1] = ultra_light_palette.red,
  [2] = ultra_light_palette.green,
  [3] = ultra_light_palette.yellow,
  [4] = ultra_light_palette.blue,
  [5] = ultra_light_palette.purple,
  [6] = ultra_light_palette.cyan,
  [7] = ultra_light_palette.line_nr,
  [8] = ultra_light_palette.fg2,
  [9] = ultra_light_palette.accent,
  [10] = ultra_light_palette.bright_green,
  [11] = ultra_light_palette.bright_yellow,
  [12] = ultra_light_palette.bright_blue,
  [13] = ultra_light_palette.bright_purple,
  [14] = ultra_light_palette.bright_cyan,
  [15] = ultra_light_palette.bg3,
}, 'Ultra ANSI light roles')

load_theme('dark', 'token-meridian')
local meridian_lualine = require('lualine.themes.token-meridian')
local meridian_palette = require('token.theme').palette('dark', 'token-meridian')
equal(meridian_lualine.normal.a.bg, meridian_palette.fg2, 'Meridian Lualine normal mode color')
equal(meridian_lualine.insert.a.bg, meridian_palette.green, 'Meridian Lualine insert mode color')
equal(meridian_lualine.visual.a.bg, meridian_palette.blue, 'Meridian Lualine visual mode color')
equal(meridian_lualine.replace.a.bg, meridian_palette.red, 'Meridian Lualine replace mode color')
equal(meridian_lualine.command.a.bg, meridian_palette.yellow, 'Meridian Lualine command mode color')
equal(meridian_lualine.terminal.a.bg, meridian_palette.cyan, 'Meridian Lualine terminal mode color')
equal(meridian_lualine.inactive.a.fg, meridian_palette.fg3, 'Meridian Lualine inactive text is not muted')
equal(require('token.terminal').colors(meridian_palette, true, 'token-meridian'), {
  [0] = '#1d1d1c',
  [1] = '#dd8384',
  [2] = '#8cbb62',
  [3] = '#c2b040',
  [4] = '#7cc1dc',
  [5] = '#c69de8',
  [6] = '#7cc1dc',
  [7] = '#b8aea1',
  [8] = '#91887d',
  [9] = '#ea9d49',
  [10] = '#8cbb62',
  [11] = '#f8c88f',
  [12] = '#7cc1dc',
  [13] = '#c69de8',
  [14] = '#7cc1dc',
  [15] = '#c9c0b1',
}, 'Meridian ANSI dark roles')

load_theme('light', 'token-meridian')
local meridian_light_palette = require('token.theme').palette('light', 'token-meridian')
equal(require('lualine.themes.token-meridian').normal.a.bg, meridian_light_palette.fg2, 'Meridian light Lualine mode')
equal(require('token.terminal').colors(meridian_light_palette, false, 'token-meridian'), {
  [0] = '#28323a',
  [1] = '#ae5158',
  [2] = '#005f2f',
  [3] = '#89661b',
  [4] = '#0048b3',
  [5] = '#832882',
  [6] = '#095b62',
  [7] = '#8f8c85',
  [8] = '#6c645b',
  [9] = '#ae5158',
  [10] = '#005f2f',
  [11] = '#7c660e',
  [12] = '#0048b3',
  [13] = '#832882',
  [14] = '#095b62',
  [15] = '#fbf9f4',
}, 'Meridian ANSI light roles')

-- Melange modes follow Melange's Lualine theme, and bright red takes its coral.
for _, background in ipairs({ 'dark', 'light' }) do
  load_theme(background, 'token-melange')
  local melange_lualine = require('lualine.themes.token-melange')
  local melange_palette = require('token.theme').palette(background, 'token-melange')
  local label = 'Melange ' .. background
  equal(melange_lualine.normal.a.bg, melange_palette.fg2, label .. ' Lualine normal mode color')
  equal(melange_lualine.insert.a.bg, melange_palette.accent, label .. ' Lualine insert mode color')
  equal(melange_lualine.visual.a.bg, melange_palette.purple, label .. ' Lualine visual mode color')
  equal(melange_lualine.replace.a.bg, melange_palette.orange, label .. ' Lualine replace mode color')
  equal(melange_lualine.command.a.bg, melange_palette.cyan, label .. ' Lualine command mode color')
  equal(melange_lualine.terminal.a.bg, melange_palette.green, label .. ' Lualine terminal mode color')
  local melange_terminal = require('token.terminal').colors(melange_palette, background == 'dark', 'token-melange')
  local default_terminal = require('token.terminal').colors(melange_palette, background == 'dark')
  equal(melange_terminal[9], melange_palette.orange, label .. ' ANSI bright red')
  default_terminal[9] = melange_palette.orange
  equal(melange_terminal, default_terminal, label .. ' ANSI otherwise follows the default roles')
end

token.setup({
  on_colors = function(colors, _, colorscheme)
    if colorscheme == 'token-meridian' then
      colors.blue = '#123456'
    end
  end,
})
load_theme('dark', 'token-meridian')
equal(vim.g.terminal_color_4, '#123456', 'Meridian ANSI colors ignored on_colors override')

token.setup({ attributes = { bold = false } })
load_theme('dark', 'token-flint')
for _, appearance in ipairs(appearances) do
  equal(
    require('lualine.themes.' .. appearance.name).normal.a.gui,
    nil,
    appearance.display_name .. ' Lualine ignored bold gate'
  )
end

-- Invalid callback output is rejected.
token.setup({
  on_highlights = function(groups)
    groups.Bad = 'invalid'
  end,
})
fails('highlight callbacks', function()
  load_theme()
end)

-- Cache configuration keys must not make compilation a requirement for dynamic loading.
token.setup({ on_colors = pairs })
load_theme()
equal(vim.g.colors_name, 'token', 'non-dumpable callback blocked dynamic loading')

-- Dynamic and compiled variants, keyed misses, terminal opt-out, and corrupt fallback.
local fail_flint_compile = false
local callback = function(groups, colors, background, colorscheme)
  if fail_flint_compile and colorscheme == 'token-flint' then
    error('injected Flint compile failure')
  end
  groups.TokenCompiled = {
    fg = colors.accent,
    bold = background == 'dark',
    italic = colorscheme == 'token-flint',
    underline = colorscheme == 'token-temper',
    undercurl = colorscheme == 'token-ultra',
    strikethrough = colorscheme == 'token-meridian',
    reverse = colorscheme == 'token-melange',
  }
end
token.setup({
  terminal_colors = false,
  plugins = { gitsigns = false, snacks = false },
  highlights = { all = { TokenCterm = { fg = '#abcdef', cterm = { bold = true } } } },
  on_highlights = callback,
})
local compile = require('token.compile')
compile.compile()
local dark_path = compile.path('dark')
local cache_paths = {}
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    local path = compile.path(background, appearance.name)
    truthy(vim.uv.fs_stat(path), appearance.name .. ' ' .. background .. ' cache missing')
    truthy(not vim.list_contains(cache_paths, path), 'cache paths collide: ' .. path)
    cache_paths[#cache_paths + 1] = path
  end
end
local cache_dir = vim.fn.stdpath('cache') .. '/token'
local legacy_hashed_cache = cache_dir .. '/dark-' .. string.rep('0', 16) .. '.lua'
local unrelated_cache_file = cache_dir .. '/notes.lua'
vim.fn.writefile({ 'legacy configuration-hashed cache' }, legacy_hashed_cache)
vim.fn.writefile({ 'unrelated' }, unrelated_cache_file)
compile.compile()
equal(vim.uv.fs_stat(legacy_hashed_cache), nil, 'compile kept a legacy configuration-hashed cache')
truthy(vim.uv.fs_stat(unrelated_cache_file), 'compile removed a file it did not write')
assert(os.remove(unrelated_cache_file))
equal(#vim.fn.glob(cache_dir .. '/*.lua', false, true), #cache_paths, 'compile left extra caches')
fail_flint_compile = true
local compile_ok, compile_error = pcall(compile.compile)
equal(compile_ok, false, 'injected Flint compilation unexpectedly succeeded')
truthy(tostring(compile_error):match('injected Flint compile failure'), 'unexpected Flint compilation failure')
for _, path in ipairs(cache_paths) do
  truthy(vim.uv.fs_stat(path), 'failed Flint rebuild removed existing cache: ' .. path)
end
equal(#vim.fn.glob(vim.fn.stdpath('cache') .. '/token/*.tmp', false, true), 0, 'failed rebuild left cache temporaries')
fail_flint_compile = false
vim.g.terminal_color_0 = 'sentinel'
load_theme('dark')
equal(vim.g.colors_name, 'token', 'compiled classic colors_name')
equal(vim.g.terminal_color_0, 'sentinel', 'compiled terminal opt-out failed')
truthy(hl('TokenCompiled').bold, 'compiled dark callback missing')
equal(hl('TokenCompiled').italic, nil, 'classic cache used Flint callback result')
truthy(hl('TokenCterm').cterm.bold, 'compiled cterm highlight missing')
load_theme('light')
equal(hl('TokenCompiled').bold, nil, 'compiled light callback result incorrect')
for name in pairs(require('token.groups.plugins.gitsigns')(require('token.theme').palette('light'))) do
  equal(hl(name), {}, 'compiled output defined a disabled integration: ' .. name)
end
load_theme('dark', 'token-flint')
equal(vim.g.colors_name, 'token-flint', 'compiled Flint colors_name')
truthy(hl('TokenCompiled').bold and hl('TokenCompiled').italic, 'compiled Flint callback result incorrect')
require('lualine.themes.token-flint')
load_theme('light', 'token-flint')
equal(package.loaded['lualine.themes.token-flint'], nil, 'compiled load kept the previous Lualine theme')
equal(vim.g.colors_name, 'token-flint', 'compiled Flint light colors_name')
truthy(hl('TokenCompiled').italic and not hl('TokenCompiled').bold, 'compiled Flint light callback result incorrect')
load_theme('dark', 'token-temper')
equal(vim.g.colors_name, 'token-temper', 'compiled Temper colors_name')
truthy(hl('TokenCompiled').bold and hl('TokenCompiled').underline, 'compiled Temper callback result incorrect')
equal(hl('TokenCompiled').italic, nil, 'Temper cache used Flint callback result')
load_theme('light', 'token-temper')
equal(vim.g.colors_name, 'token-temper', 'compiled Temper light colors_name')
truthy(
  hl('TokenCompiled').underline and not hl('TokenCompiled').bold,
  'compiled Temper light callback result incorrect'
)
load_theme('dark', 'token-ultra')
equal(vim.g.colors_name, 'token-ultra', 'compiled Ultra colors_name')
truthy(hl('TokenCompiled').bold and hl('TokenCompiled').undercurl, 'compiled Ultra callback result incorrect')
equal(hl('TokenCompiled').italic, nil, 'Ultra cache used Flint callback result')
load_theme('light', 'token-ultra')
equal(vim.g.colors_name, 'token-ultra', 'compiled Ultra light colors_name')
truthy(hl('TokenCompiled').undercurl and not hl('TokenCompiled').bold, 'compiled Ultra light callback result incorrect')
load_theme('dark', 'token-meridian')
equal(vim.g.colors_name, 'token-meridian', 'compiled Meridian colors_name')
truthy(hl('TokenCompiled').bold and hl('TokenCompiled').strikethrough, 'compiled Meridian callback result incorrect')
load_theme('light', 'token-meridian')
equal(vim.g.colors_name, 'token-meridian', 'compiled Meridian light colors_name')
truthy(
  hl('TokenCompiled').strikethrough and not hl('TokenCompiled').bold,
  'compiled Meridian light callback result incorrect'
)
load_theme('dark', 'token-melange')
equal(vim.g.colors_name, 'token-melange', 'compiled Melange colors_name')
truthy(hl('TokenCompiled').bold and hl('TokenCompiled').reverse, 'compiled Melange callback result incorrect')
equal(hl('TokenCompiled').strikethrough, nil, 'Melange cache used Meridian callback result')
load_theme('light', 'token-melange')
equal(vim.g.colors_name, 'token-melange', 'compiled Melange light colors_name')
truthy(hl('TokenCompiled').reverse and not hl('TokenCompiled').bold, 'compiled Melange light callback result incorrect')

token.setup({ transparent = true })
for _, appearance in ipairs(appearances) do
  equal(
    compile.load('dark', appearance.name),
    false,
    'configuration change reused the stale ' .. appearance.name .. ' cache'
  )
end
truthy(vim.uv.fs_stat(dark_path), 'configuration mismatch removed a cache another instance may use')

token.setup({
  terminal_colors = false,
  plugins = { gitsigns = false, snacks = false },
  highlights = { all = { TokenCterm = { fg = '#abcdef', cterm = { bold = true } } } },
  on_highlights = callback,
})
truthy(compile.load('dark'), 'matching configuration did not reuse its cache')

-- A corrupt cache falls back and is removed without affecting any other appearance.
for _, appearance in ipairs(appearances) do
  local name = appearance.name
  local path = compile.path('dark', name)
  local intact = path .. '.intact'
  assert(vim.uv.fs_copyfile(path, intact))
  local corrupt_file = assert(io.open(path, 'wb'))
  assert(corrupt_file:write('corrupt'))
  assert(corrupt_file:close())
  equal(compile.load('dark', name), false, 'corrupt ' .. name .. ' cache did not fall back')
  equal(vim.uv.fs_stat(path), nil, 'corrupt ' .. name .. ' cache was not removed')
  for _, other in ipairs(appearances) do
    if other.name ~= name then
      truthy(compile.load('dark', other.name), 'corrupt ' .. name .. ' cache affected ' .. other.name)
    end
  end
  assert(vim.uv.fs_rename(intact, path))
end

local file = assert(io.open(dark_path, 'wb'))
assert(file:write(string.dump(function()
  vim.g.token_legacy_cache_applied = true
end)))
assert(file:close())
vim.g.token_legacy_cache_applied = nil
equal(compile.load('dark'), false, 'legacy executable cache did not fall back')
equal(vim.g.token_legacy_cache_applied, nil, 'legacy executable cache was applied')
equal(vim.uv.fs_stat(dark_path), nil, 'legacy executable cache was not removed')

local failed_cache = assert(
  load(
    string.format(
      'return { format = 2, config = %q, apply = function() error({ message = "cache execution failed" }) end }',
      compile.config_key()
    )
  )
)
file = assert(io.open(dark_path, 'wb'))
assert(file:write('token-cache-v1\n' .. string.dump(failed_cache)))
assert(file:close())
load_theme('dark')
truthy(hl('TokenCompiled').bold, 'failed compiled cache did not reach dynamic fallback')
equal(vim.uv.fs_stat(dark_path), nil, 'failed compiled cache was not removed')

-- Clearing removes every compiled and legacy cache and nothing else.
compile.compile()
truthy(compile.load('dark'), 'cache did not load before clearing')
vim.fn.writefile({ 'legacy configuration-hashed cache' }, legacy_hashed_cache)
vim.fn.writefile({ 'unrelated' }, unrelated_cache_file)
compile.clear()
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    equal(
      vim.uv.fs_stat(compile.path(background, appearance.name)),
      nil,
      'clear kept the ' .. appearance.name .. ' ' .. background .. ' cache'
    )
  end
end
equal(vim.uv.fs_stat(legacy_hashed_cache), nil, 'clear kept a legacy configuration-hashed cache')
truthy(vim.uv.fs_stat(unrelated_cache_file), 'clear removed a file it did not write')
assert(os.remove(unrelated_cache_file))
equal(compile.load('dark'), false, 'cleared cache still loaded')
compile.clear()

-- A restarted Neovim accepts the cache. LuaJIT orders table literals in a plain
-- `string.dump` differently in each process, so only new processes can show it.
-- The nested function changes later dumps once the callback has run a few times.
local restart_callback = [[
return function(groups, colors)
  local function set(name, highlight)
    groups[name] = highlight
  end
  set('TokenA', { fg = colors.accent, bg = colors.bg0, bold = true, italic = true, underline = true })
  set('TokenB', { fg = colors.fg0, bg = colors.bg1, sp = colors.red, undercurl = true, nocombine = true })
end
]]
local function use_callback(source)
  token.setup({ on_highlights = assert(load(source))() })
end
use_callback(restart_callback)
for _ = 1, 4 do
  load_theme('dark')
end
compile.compile()
compile.compile()
truthy(compile.load('dark'), 'running a callback invalidated its cache')
local restart_script = vim.fn.tempname()
vim.fn.writefile(
  vim.split(
    string.format(
      [[
vim.opt.runtimepath:append(%q)
require('token').setup({ on_highlights = assert(load(%q))() })
io.write(tostring(require('token.compile').load('dark')))
]],
      root,
      restart_callback
    ),
    '\n'
  ),
  restart_script
)
for _ = 1, 4 do
  local restarted = vim
    .system({ vim.v.progpath, '--headless', '-u', 'NONE', '-l', restart_script }, { text = true })
    :wait(30000)
  equal(restarted.code, 0, 'restarted Neovim failed: ' .. tostring(restarted.stderr))
  equal(restarted.stdout, 'true', 'restarted Neovim ignored a matching cache')
end
assert(os.remove(restart_script))
use_callback('\n\n' .. restart_callback)
truthy(compile.load('dark'), 'moving a callback to another line invalidated the cache')
use_callback((restart_callback:gsub('colors%.red', 'colors.blue')))
equal(compile.load('dark'), false, 'changed callback body reused the stale cache')
compile.clear()

-- Complete dynamic and compiled maps, including ANSI colors, must match for both registry modes.
local function applied_groups(groups)
  local result = {}
  for name in pairs(groups) do
    result[name] = vim.api.nvim_get_hl(0, { name = name, link = true })
  end
  return result
end

local function terminal_colors()
  local result = {}
  for index = 0, 15 do
    result[index] = vim.g['terminal_color_' .. index]
    truthy(result[index], 'terminal color ' .. index .. ' is missing')
  end
  return result
end

local function parity(config, label)
  token.setup(config)
  local expected = {}
  for _, appearance in ipairs(appearances) do
    expected[appearance.name] = {}
    for _, background in ipairs({ 'dark', 'light' }) do
      local _, groups = require('token.theme').build(background, appearance.name)
      for name in pairs(provider_links) do
        truthy(groups[name], label .. ' provider group missing: ' .. name)
      end
      if label == 'all-plugin' then
        for name, target in pairs(sidekick_links) do
          equal(groups[name], { link = target }, 'all-plugin Sidekick link for ' .. name)
        end
        for _, group in ipairs(mini_statuscolumn_links) do
          truthy(
            groups[group[1]],
            'all-plugin groups omit ' .. group[1] .. ' for ' .. appearance.name .. ' ' .. background
          )
        end
      end
      expected[appearance.name][background] = groups
      os.remove(compile.path(background, appearance.name))
    end
  end

  local dynamic = {}
  for _, appearance in ipairs(appearances) do
    dynamic[appearance.name] = {}
    for _, background in ipairs({ 'dark', 'light' }) do
      for index = 0, 15 do
        vim.g['terminal_color_' .. index] = nil
      end
      equal(
        compile.load(background, appearance.name),
        false,
        label .. ' unexpectedly found a compiled cache for ' .. appearance.name
      )
      load_theme(background, appearance.name)
      equal(vim.g.colors_name, appearance.name, label .. ' dynamic colors_name for ' .. appearance.name)
      dynamic[appearance.name][background] = {
        groups = applied_groups(expected[appearance.name][background]),
        terminal = terminal_colors(),
      }
    end
  end

  compile.compile()
  for _, appearance in ipairs(appearances) do
    for _, background in ipairs({ 'dark', 'light' }) do
      for index = 0, 15 do
        vim.g['terminal_color_' .. index] = nil
      end
      truthy(
        vim.uv.fs_stat(compile.path(background, appearance.name)),
        label .. ' compiled cache is missing for ' .. appearance.name
      )
      vim.o.background = background
      truthy(compile.load(background, appearance.name), label .. ' compiled cache did not load for ' .. appearance.name)
      equal(vim.g.colors_name, appearance.name, label .. ' compiled colors_name for ' .. appearance.name)
      equal(
        applied_groups(expected[appearance.name][background]),
        dynamic[appearance.name][background].groups,
        label .. ' group parity for ' .. appearance.name .. ' ' .. background
      )
      equal(
        terminal_colors(),
        dynamic[appearance.name][background].terminal,
        label .. ' terminal parity for ' .. appearance.name .. ' ' .. background
      )
    end
  end
end

parity({}, 'core-only')
parity({ plugins = { all = true } }, 'all-plugin')
parity({ styles = style_reach }, 'styled')

-- Syntax roles keep one hierarchy in every variant: text steps down from normal
-- through operators to comments, comments stay above WCAG AA on the cursor line,
-- and no colored role outranks keywords.
token.setup()
for _, appearance in ipairs(appearances) do
  for _, background in ipairs({ 'dark', 'light' }) do
    load_theme(background, appearance.name)
    local label = appearance.name .. ' ' .. background
    local function ratio(group, surface_group)
      local surface = hl(surface_group or 'Normal').bg
      return contrast(string.format('#%06x', hl(group).fg), string.format('#%06x', surface))
    end
    truthy(ratio('@comment') < ratio('@operator') - 0.5, 'comments sit below operators for ' .. label)
    truthy(ratio('@operator') < ratio('@variable') - 0.5, 'operators sit below normal text for ' .. label)
    truthy(ratio('@comment', 'CursorLine') >= 4.5, 'comments keep AA on the cursor line for ' .. label)
    equal(ratio('@punctuation.delimiter'), ratio('@comment'), 'punctuation sits on the comment tier for ' .. label)
    for _, group in ipairs({ '@function', '@function.call', '@string', '@number', '@constant', '@type' }) do
      truthy(ratio(group) <= ratio('@keyword') + 0.1, group .. ' does not outrank keywords for ' .. label)
    end
    -- Exception keywords such as `try` and `catch` stand apart from other keywords.
    truthy(hl('@keyword.exception').fg ~= hl('@keyword').fg, 'exception keywords differ from keywords for ' .. label)
    truthy(ratio('@property') < ratio('@function'), 'properties sit below functions for ' .. label)
    truthy(hl('@property').fg ~= hl('@variable').fg, 'properties differ from variables for ' .. label)
    equal(hl('@variable.member').fg, hl('@property').fg, 'members match properties for ' .. label)
    -- Unused code fades below comments in both variants and stays above 3:1.
    truthy(ratio('DiagnosticUnnecessary') < ratio('@comment') - 0.5, 'unused code sits below comments for ' .. label)
    truthy(ratio('DiagnosticUnnecessary') >= 3, 'unused code stays readable for ' .. label)
    -- Word operators take the operator color and the keyword weight.
    equal(hl('@keyword.operator').fg, hl('@operator').fg, 'word operators use the operator color for ' .. label)
    equal(hl('@keyword.operator').bold, true, 'word operators stay bold for ' .. label)
    -- Docstrings read as comments, and Lua table braces as punctuation.
    equal(hl('@string.documentation'), hl('@comment'), 'docstrings match comments for ' .. label)
    equal(hl('@constructor.lua'), hl('@punctuation.bracket'), 'Lua table braces match brackets for ' .. label)
    -- The accent block cursor stays visible on the current search match.
    truthy(
      contrast(string.format('#%06x', hl('Cursor').bg), string.format('#%06x', hl('CurSearch').bg)) >= 3,
      'the cursor stands out on the current match for ' .. label
    )
  end
end

print('token: headless tests passed')
