#!/usr/bin/env luajit

-- Generates contrib/ theme files from the canonical palette.
-- Run: luajit scripts/gen_contrib.lua [--verify]

local function parse_args(args)
  if #args == 0 then
    return false
  end
  if #args == 1 and args[1] == '--verify' then
    return true
  end

  io.stderr:write('Usage: luajit scripts/gen_contrib.lua [--verify]\n')
  os.exit(2)
end

local verify = parse_args(arg)

package.path = 'lua/?.lua;lua/?/init.lua;scripts/?.lua;' .. package.path

local appearance_registry = require('token.appearance')
local gen_emacs = require('gen_emacs')
local terminal = require('token.terminal')
local typography = require('token.typography')

local lib = require('gen_lib')
local strip = lib.strip
local ns_color_archive = lib.ns_color_archive
local rgb_fmt = lib.rgb_fmt
local sgr_rgb = lib.sgr_rgb
local sgr_bg_rgb = lib.sgr_bg_rgb
local write_if_changed = lib.write_if_changed
local list_files = lib.list_files
local unexpected_paths = lib.unexpected_paths
local extend_lines = lib.extend_lines

local function variant_name(appearance, variant)
  return appearance.display_name .. ' ' .. (variant == 'dark' and 'Dark' or 'Light')
end

local function role_profile(p, variant, appearance)
  if not appearance.roles then
    return nil
  end
  return appearance_registry.roles(appearance.name, p, variant == 'dark')
end

-- Heading colors 1 through 6 for one appearance and variant. Role profiles own
-- their cycle; classic Token's cycle is owned by the runtime Treesitter groups,
-- so generated formats cannot drift from Neovim.
local function heading_colors(p, profile)
  if profile then
    return profile.headings
  end
  local groups = require('token.groups.treesitter')(p)
  local headings = {}
  for level = 1, 6 do
    headings[level] = groups['@markup.heading.' .. level].fg
  end
  return headings
end

-- An empty style is meaningful. TextMate rules inherit `fontStyle` from less
-- specific matches, so without it `keyword.operator` picks up the bold of
-- `keyword` and calls pick up the bold of `entity.name.function`.
local function textmate_style(role)
  local attributes = typography.attributes(role)
  local styles = {}
  for _, attribute in ipairs({ 'italic', 'bold', 'underline' }) do
    if attributes[attribute] then
      styles[#styles + 1] = attribute
    end
  end
  return table.concat(styles, ' ')
end

-- Rules carry no font style of their own; the fourth slot is filled here from
-- `token.typography` so the shared profile is the only owner of attributes.
local function apply_textmate_typography(rules)
  for _, rule in ipairs(rules) do
    rule[4] = textmate_style(typography.role('textmate', rule[1]) or 'regular')
  end
  return rules
end

local function decorated_options(options, format, name)
  local role = typography.role(format, name)
  if not role then
    return options
  end
  local result = {}
  for key, value in pairs(options) do
    result[key] = value
  end
  for attribute, value in pairs(typography.attributes(role)) do
    result[attribute] = value or nil
  end
  return result
end

local function json_escape(s)
  return s:gsub('[%z\1-\31\\"]', function(c)
    local escapes = {
      ['"'] = '\\"',
      ['\\'] = '\\\\',
      ['\b'] = '\\b',
      ['\f'] = '\\f',
      ['\n'] = '\\n',
      ['\r'] = '\\r',
      ['\t'] = '\\t',
    }
    return escapes[c] or string.format('\\u%04x', c:byte())
  end)
end

local function json_object(entries)
  return { __json_object = entries }
end

local function json_encode(value, indent)
  indent = indent or 0
  local t = type(value)
  if t == 'string' then
    return '"' .. json_escape(value) .. '"'
  end
  if t == 'number' or t == 'boolean' then
    return tostring(value)
  end
  if value == nil then
    return 'null'
  end

  local pad = string.rep(' ', indent)
  local child_pad = string.rep(' ', indent + 2)
  local lines = {}

  if value.__json_object then
    if #value.__json_object == 0 then
      return '{}'
    end
    lines[#lines + 1] = '{'
    for i, entry in ipairs(value.__json_object) do
      local suffix = i < #value.__json_object and ',' or ''
      lines[#lines + 1] = child_pad .. json_encode(entry[1]) .. ': ' .. json_encode(entry[2], indent + 2) .. suffix
    end
    lines[#lines + 1] = pad .. '}'
    return table.concat(lines, '\n')
  end

  if #value == 0 then
    return '[]'
  end
  lines[#lines + 1] = '['
  for i, item in ipairs(value) do
    local suffix = i < #value and ',' or ''
    lines[#lines + 1] = child_pad .. json_encode(item, indent + 2) .. suffix
  end
  lines[#lines + 1] = pad .. ']'
  return table.concat(lines, '\n')
end

-- ---------------------------------------------------------------------------
-- carapace (styles.json)
-- ---------------------------------------------------------------------------

local function gen_carapace(p, variant, _term, appearance)
  local function q(key, color)
    return '    "' .. key .. '": "' .. color .. '"'
  end

  local entries = {
    q('Description', p.fg2),
    q('Error', p.red),
    q('FlagArg', p.blue),
    q('FlagMultiArg', p.purple),
    q('FlagNoArg', p.fg1),
    q('FlagOptArg', p.cyan),
    q('Highlight1', p.blue),
    q('Highlight2', p.green),
    q('Highlight3', p.accent2),
    q('Highlight4', p.purple),
    q('Highlight5', p.cyan),
    q('Highlight6', p.yellow),
    q('Highlight7', p.accent),
    q('Highlight8', p.red),
    q('Highlight9', p.fg1),
    q('Highlight10', p.fg2),
    q('Highlight11', p.olive),
    q('Highlight12', p.accent2),
    q('KeywordAmbiguous', p.yellow),
    q('KeywordNegative', p.red),
    q('KeywordPositive', p.green),
    q('KeywordUnknown', p.fg2),
    q('LogLevelCritical', p.red),
    q('LogLevelDebug', p.fg2),
    q('LogLevelError', p.red),
    q('LogLevelFatal', p.red),
    q('LogLevelInfo', p.blue),
    q('LogLevelTrace', p.fg2),
    q('LogLevelWarning', p.yellow),
    q('Usage', p.fg2),
    q('Value', p.fg1),
  }

  local content = table.concat({
    '{',
    '  "carapace": {',
    table.concat(entries, ',\n'),
    '  }',
    '}',
    '',
  }, '\n')

  return { path = 'contrib/carapace/' .. appearance.slug .. '-' .. variant .. '.json', content = content }
end

-- ---------------------------------------------------------------------------
-- ChatGPT desktop (codex-theme-v1 share string)
-- ---------------------------------------------------------------------------

local function gen_chatgpt(p, variant, appearance)
  local theme = json_object({
    { 'codeThemeId', 'codex' },
    {
      'theme',
      json_object({
        { 'accent', p.accent },
        { 'contrast', variant == 'dark' and 60 or 45 },
        { 'fonts', json_object({ { 'code', nil }, { 'ui', nil } }) },
        { 'ink', p.fg0 },
        { 'opaqueWindows', false },
        {
          'semanticColors',
          json_object({
            { 'diffAdded', p.gsign_add },
            { 'diffRemoved', p.gsign_del },
            { 'skill', p.purple },
          }),
        },
        { 'surface', p.bg3 },
      }),
    },
    { 'variant', variant },
  })
  local payload = json_encode(theme):gsub('\n%s*', '')

  return {
    path = 'contrib/chatgpt/' .. appearance.slug .. '-' .. variant .. '.txt',
    content = 'codex-theme-v1:' .. payload .. '\n',
  }
end

-- ---------------------------------------------------------------------------
-- bat (.tmTheme)
-- ---------------------------------------------------------------------------

local function xml_escape(s)
  return s:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;')
end

local function tmtheme_entry(name, scope, fg, style)
  local lines = {
    '    <dict>',
    '      <key>name</key>',
    '      <string>' .. xml_escape(name) .. '</string>',
    '      <key>scope</key>',
    '      <string>' .. xml_escape(scope) .. '</string>',
    '      <key>settings</key>',
    '      <dict>',
  }
  if fg then
    lines[#lines + 1] = '        <key>foreground</key>'
    lines[#lines + 1] = '        <string>' .. fg .. '</string>'
  end
  if style then
    lines[#lines + 1] = '        <key>fontStyle</key>'
    lines[#lines + 1] = '        <string>' .. style .. '</string>'
  end
  lines[#lines + 1] = '      </dict>'
  lines[#lines + 1] = '    </dict>'
  return table.concat(lines, '\n')
end

-- The TypeScript, Java, Rust, C, Go and shell grammars tag call sites with
-- `entity.name.function` too, so these scopes keep calls out of the definition rule.
local function_call_scopes = table.concat({
  'meta.function-call',
  'variable.function',
  'meta.function-call entity.name.function',
  'meta.function.call entity.name.function',
  'meta.method-call entity.name.function',
  'entity.name.function.call',
  'entity.name.function.support',
  'entity.name.function.decorator',
  'entity.name.function.macro',
  'entity.name.function.tagged-template',
}, ', ')

-- Plain `entity.name.type` also tags references, such as Rust's `i32` and Go
-- parameter types, so only these scopes count as definitions.
local type_definition_scopes = table.concat({
  'entity.name.type.class',
  'entity.name.type.interface',
  'entity.name.type.struct',
  'entity.name.type.enum',
  'entity.name.type.alias',
  'entity.name.class',
  'entity.name.struct',
  'entity.name.interface',
  'entity.name.enum',
}, ', ')

-- `storage.type` covers types, but these scopes are the words `const`, `class`,
-- `def` and `struct`, which Tree-sitter tags as keywords.
local declaration_keyword_scopes = table.concat({
  'storage.type.function',
  'storage.type.class',
  'storage.type.interface',
  'storage.type.enum',
  'storage.type.struct',
  'storage.type.type',
  'storage.type.namespace',
  'storage.type.keyword',
  'storage.type.ts',
  'storage.type.tsx',
  'storage.type.js',
  'storage.type.rust',
}, ', ')

-- Word operators keep the operator color and take the keyword weight, as
-- `@keyword.operator` does in Neovim.
local word_operator_scopes = table.concat({
  'keyword.operator.word',
  'keyword.operator.logical.python',
  'keyword.operator.expression',
  'keyword.operator.new',
}, ', ')

-- The second selector covers the quotes, which `punctuation.definition.string`
-- would otherwise leave in the string color.
local docstring_scopes = 'string.quoted.docstring, string.quoted.docstring punctuation.definition.string'

-- Grammars scope the keys of CSS, JSON, TOML and YAML as types or tags; Neovim
-- colors them as properties.
local property_scopes =
  'variable.object.property, variable.other.property, variable.other.member, meta.object-literal.key, support.type.property-name, support.type.vendored.property-name, entity.name.tag.toml, entity.name.tag.yaml'

local function textmate_scope_rules(p, appearance, variant)
  local profile = role_profile(p, variant, appearance)
  local headings = heading_colors(p, profile)
  if profile then
    local r = profile.syntax
    local number = r.number or r.literal
    local property = r.property or r.variable
    local exception = r.exception or r.control
    local tag_attribute = r.tag_attribute or r.attribute

    local rules = {
      { 'Comment', 'comment, punctuation.definition.comment', r.comment.fg, nil },
      {
        'Keyword',
        'keyword, keyword.control, keyword.other, storage.modifier',
        r.control.fg,
        nil,
      },
      { 'Declaration keyword', declaration_keyword_scopes, r.control.fg, nil },
      { 'Operator', 'keyword.operator, storage.type.function.arrow', r.operator.fg, nil },
      { 'Word operator', word_operator_scopes, r.operator.fg, nil },
      {
        'Function definition',
        'entity.name.function, meta.function.definition entity.name',
        r.definition.fg,
        nil,
      },
      { 'Function call', function_call_scopes, r.call.fg, nil },
      { 'Built-in function', 'support.function', r.builtin.fg, nil },
      { 'String', 'string, punctuation.definition.string', r.literal.fg, nil },
      { 'Docstring', docstring_scopes, r.comment.fg, nil },
      {
        'Literal',
        r.number and 'constant, constant.language, support.constant, variable.other.constant'
          or 'constant, constant.language, constant.numeric, support.constant, variable.other.constant',
        r.literal.fg,
        nil,
      },
      { 'Type definition', type_definition_scopes, r.definition.fg, nil },
      {
        'Type reference',
        'entity.name.type, storage.type, support.type, support.class, entity.other.inherited-class',
        r.type.fg,
        nil,
      },
      {
        'Module',
        'entity.name.namespace, entity.name.type.module, support.module',
        r.type.fg,
        nil,
      },
      {
        'Preprocessor',
        'keyword.control.import, keyword.control.export, keyword.control.directive, keyword.preprocessor, keyword.other.import, keyword.other.package, keyword.other.using',
        r.control.fg,
        nil,
      },
      { 'Macro', 'entity.name.function.preprocessor', r.control.fg, nil },
      { 'Tag', 'entity.name.tag', r.tag.fg, nil },
      {
        'Tag attribute',
        'entity.other.attribute-name',
        tag_attribute.fg,
        nil,
      },
      {
        'Attribute',
        'meta.annotation, storage.type.annotation',
        r.attribute.fg,
        nil,
      },
      { 'Label', 'entity.name.label, constant.other.label', r.control.fg, nil },
      { 'Built-in symbol', 'variable.language', r.builtin.fg, nil },
      { 'Debug', 'keyword.other.debugger', exception.fg, nil },
      {
        'Exception',
        'keyword.control.exception, keyword.control.trycatch',
        exception.fg,
        nil,
      },
      { 'Identifier', 'variable, support.variable, meta.definition.variable', r.variable.fg, nil },
      { 'Property', property_scopes, property.fg, nil },
      { 'Delimiter', 'punctuation, meta.brace, meta.delimiter, meta.bracket', r.punctuation.fg, nil },
      { 'Parameter', 'variable.parameter', r.parameter.fg, nil },
      { 'Heading 1', 'heading.1.markdown, markup.heading.setext.1.markdown', headings[1], nil },
      { 'Heading 2', 'heading.2.markdown, markup.heading.setext.2.markdown', headings[2], nil },
      { 'Heading 3', 'heading.3.markdown', headings[3], nil },
      { 'Heading 4', 'heading.4.markdown', headings[4], nil },
      { 'Heading 5', 'heading.5.markdown', headings[5], nil },
      { 'Heading 6', 'heading.6.markdown', headings[6], nil },
      { 'Heading delimiter', 'punctuation.definition.heading.markdown', r.comment.fg, nil },
      { 'Markup link', 'markup.underline.link, string.other.link', r.link.fg, nil },
      {
        'Markup link text',
        'string.other.link.title.markdown, constant.other.reference.link.markdown',
        r.link.fg,
        nil,
      },
      {
        'Markup code',
        'markup.fenced_code.block.markdown, markup.inline.raw.string.markdown, markup.raw',
        r.literal.fg,
        nil,
      },
      {
        'Markup code delimiter',
        'punctuation.definition.markdown, punctuation.definition.raw.markdown',
        r.comment.fg,
        nil,
      },
      {
        'Markup list',
        'punctuation.definition.list.begin.markdown, markup.list',
        r.control.fg,
        nil,
      },
      { 'Markup bold', 'markup.bold', nil, nil },
      { 'Markup italic', 'markup.italic', nil, nil },
      { 'Markup bold italic', 'markup.bold markup.italic, markup.italic markup.bold', nil, nil },
      { 'Markup quote', 'markup.quote', r.quote.fg, nil },
      { 'Diff added', 'markup.inserted, meta.diff.header.to-file', p.green, nil },
      { 'Diff deleted', 'markup.deleted, meta.diff.header.from-file', p.red, nil },
      { 'Diff changed', 'markup.changed', p.yellow, nil },
      { 'GitGutter inserted', 'markup.inserted.git_gutter', p.green, nil },
      { 'GitGutter deleted', 'markup.deleted.git_gutter', p.red, nil },
      { 'GitGutter changed', 'markup.changed.git_gutter', p.yellow, nil },
      { 'GitGutter untracked', 'markup.untracked.git_gutter', p.fg3, nil },
      { 'GitGutter ignored', 'markup.ignored.git_gutter', p.fg3, nil },
    }
    if r.number then
      for index, rule in ipairs(rules) do
        if rule[1] == 'Literal' then
          table.insert(rules, index, { 'Number', 'constant.numeric, constant.language.boolean', number.fg, nil })
          break
        end
      end
    end
    return rules
  end
  return {
    { 'Comment', 'comment, punctuation.definition.comment', p.comment, nil },
    { 'Keyword', 'keyword, keyword.control, keyword.other', p.accent2, nil },
    { 'Storage', 'storage, storage.modifier', p.accent2, nil },
    { 'Operator', 'keyword.operator, storage.type.function.arrow', p.fg1, nil },
    { 'Word operator', word_operator_scopes, p.fg1, nil },
    {
      'Function definition',
      'entity.name.function, meta.function.definition entity.name',
      p.accent,
      nil,
    },
    { 'Function call', function_call_scopes, p.accent, nil },
    { 'Built-in function', 'support.function', p.accent, nil },
    { 'String', 'string, punctuation.definition.string', p.green, nil },
    { 'Docstring', docstring_scopes, p.comment, nil },
    { 'String escape', 'constant.character.escape', p.purple, nil },
    { 'Boolean', 'constant.language', p.orange, nil },
    { 'Number', 'constant.numeric', p.orange, nil },
    { 'Constant', 'constant, support.constant, variable.other.constant', p.purple, nil },
    { 'Type definition', type_definition_scopes, p.blue, nil },
    { 'Type', 'entity.name.type, storage.type, support.type, entity.other.inherited-class', p.blue, nil },
    { 'Declaration keyword', declaration_keyword_scopes, p.accent2, nil },
    { 'Class', 'support.class', p.blue, nil },
    { 'Module', 'entity.name.namespace, entity.name.type.module, support.module', p.blue, nil },
    {
      'PreProc',
      'keyword.control.import, keyword.control.export, keyword.control.directive, keyword.preprocessor',
      p.purple,
      nil,
    },
    { 'Include', 'keyword.other.import, keyword.other.package, keyword.other.using', p.purple, nil },
    { 'Macro', 'entity.name.function.preprocessor', p.purple, nil },
    { 'Tag', 'entity.name.tag', p.purple, nil },
    { 'Tag attribute', 'entity.other.attribute-name', p.accent2, nil },
    { 'Attribute', 'meta.annotation, storage.type.annotation', p.purple, nil },
    { 'Label', 'entity.name.label, constant.other.label', p.accent2, nil },
    { 'Special', 'variable.language', p.purple, nil },
    { 'Debug', 'keyword.other.debugger', p.red, nil },
    { 'Exception', 'keyword.control.exception, keyword.control.trycatch', p.red, nil },
    { 'Identifier', 'variable, support.variable, meta.definition.variable', p.fg0, nil },
    { 'Property', property_scopes, p.property, nil },
    { 'Delimiter', 'punctuation, meta.brace, meta.delimiter, meta.bracket', p.comment, nil },
    { 'Parameter', 'variable.parameter', p.fg1, nil },
    { 'Heading 1', 'heading.1.markdown, markup.heading.setext.1.markdown', headings[1], nil },
    { 'Heading 2', 'heading.2.markdown, markup.heading.setext.2.markdown', headings[2], nil },
    { 'Heading 3', 'heading.3.markdown', headings[3], nil },
    { 'Heading 4', 'heading.4.markdown', headings[4], nil },
    { 'Heading 5', 'heading.5.markdown', headings[5], nil },
    { 'Heading 6', 'heading.6.markdown', headings[6], nil },
    { 'Heading delimiter', 'punctuation.definition.heading.markdown', p.comment, nil },
    { 'Markup link', 'markup.underline.link, string.other.link', p.blue, nil },
    { 'Markup link text', 'string.other.link.title.markdown, constant.other.reference.link.markdown', p.blue, nil },
    { 'Markup code', 'markup.fenced_code.block.markdown, markup.inline.raw.string.markdown, markup.raw', p.green, nil },
    { 'Markup code delimiter', 'punctuation.definition.markdown, punctuation.definition.raw.markdown', p.comment, nil },
    { 'Markup list', 'punctuation.definition.list.begin.markdown, markup.list', p.accent2, nil },
    { 'Markup bold', 'markup.bold', nil, nil },
    { 'Markup italic', 'markup.italic', nil, nil },
    { 'Markup bold italic', 'markup.bold markup.italic, markup.italic markup.bold', nil, nil },
    { 'Markup quote', 'markup.quote', p.fg2, nil },
    { 'Diff added', 'markup.inserted, meta.diff.header.to-file', p.green, nil },
    { 'Diff deleted', 'markup.deleted, meta.diff.header.from-file', p.red, nil },
    { 'Diff changed', 'markup.changed', p.yellow, nil },
    { 'GitGutter inserted', 'markup.inserted.git_gutter', p.green, nil },
    { 'GitGutter deleted', 'markup.deleted.git_gutter', p.red, nil },
    { 'GitGutter changed', 'markup.changed.git_gutter', p.yellow, nil },
    { 'GitGutter untracked', 'markup.untracked.git_gutter', p.fg3, nil },
    { 'GitGutter ignored', 'markup.ignored.git_gutter', p.fg3, nil },
  }
end

local function tmtheme_content(p, variant, appearance)
  local name = appearance.slug .. '-' .. variant

  local scopes = {}
  for _, rule in ipairs(apply_textmate_typography(textmate_scope_rules(p, appearance, variant))) do
    scopes[#scopes + 1] = tmtheme_entry(rule[1], rule[2], rule[3], rule[4])
  end

  local content = table.concat({
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<!-- Generated by token colorscheme. Do not edit manually. -->',
    '<plist version="1.0">',
    '  <dict>',
    '    <key>name</key>',
    '    <string>' .. name .. '</string>',
    '    <key>settings</key>',
    '    <array>',
    '      <dict>',
    '        <key>settings</key>',
    '        <dict>',
    '          <key>background</key>',
    '          <string>' .. p.bg3 .. '</string>',
    '          <key>foreground</key>',
    '          <string>' .. p.fg0 .. '</string>',
    '          <key>caret</key>',
    '          <string>' .. p.accent .. '</string>',
    '          <key>lineHighlight</key>',
    '          <string>' .. p.bg5 .. '40</string>',
    '          <key>selection</key>',
    '          <string>' .. p.sel .. 'cc</string>',
    '          <key>activeGuide</key>',
    '          <string>' .. p.fg2 .. '20</string>',
    '          <key>findHighlight</key>',
    '          <string>' .. p.match .. '</string>',
    '          <key>misspelling</key>',
    '          <string>' .. p.red .. '</string>',
    '        </dict>',
    '      </dict>',
    table.concat(scopes, '\n'),
    '    </array>',
    '  </dict>',
    '</plist>',
    '',
  }, '\n')

  return content
end

local function gen_bat(p, variant, _term, appearance)
  local name = appearance.slug .. '-' .. variant
  return { path = 'contrib/bat/' .. name .. '.tmTheme', content = tmtheme_content(p, variant, appearance) }
end

-- ---------------------------------------------------------------------------
-- Sublime Text (.sublime-color-scheme)
-- ---------------------------------------------------------------------------

local function gen_sublime(p, variant, _term, appearance)
  local name = variant_name(appearance, variant)

  local rules = {}
  for _, rule in ipairs(apply_textmate_typography(textmate_scope_rules(p, appearance, variant))) do
    local entries = {
      { 'name', rule[1] },
      { 'scope', rule[2] },
    }
    if rule[3] then
      entries[#entries + 1] = { 'foreground', rule[3] }
    end
    if rule[4] then
      entries[#entries + 1] = { 'font_style', rule[4] }
    end
    rules[#rules + 1] = json_object(entries)
  end

  local scheme = json_object({
    { 'name', name },
    { 'author', 'Generated by token colorscheme' },
    { 'variables', json_object({}) },
    {
      'globals',
      json_object({
        { 'background', p.bg3 },
        { 'foreground', p.fg0 },
        { 'caret', p.accent },
        { 'line_highlight', p.bg5 .. '40' },
        { 'selection', p.sel },
        { 'selection_border', p.sel },
        { 'inactive_selection', p.bg4 },
        { 'misspelling', p.red },
        { 'find_highlight', p.match },
        { 'find_highlight_foreground', p.fg0 },
        { 'gutter_foreground', p.line_nr },
        { 'guide', p.fg3 .. '40' },
        { 'active_guide', p.fg2 .. '80' },
        { 'accent', p.accent },
      }),
    },
    { 'rules', rules },
  })

  local content = table.concat({
    '// Generated by token colorscheme. Do not edit manually.',
    json_encode(scheme),
    '',
  }, '\n')

  return {
    path = 'contrib/sublime/' .. appearance.slug .. '-' .. variant .. '.sublime-color-scheme',
    content = content,
  }
end

-- ---------------------------------------------------------------------------
-- GtkSourceView (.xml) -- gedit / gnome-text-editor
-- ---------------------------------------------------------------------------

local function gtk_style(name, opts)
  local attrs = { '    <style name="' .. name .. '"' }
  if opts.fg then
    attrs[#attrs + 1] = ' foreground="' .. opts.fg .. '"'
  end
  if opts.bg then
    attrs[#attrs + 1] = ' background="' .. opts.bg .. '"'
  end
  if opts.bold then
    attrs[#attrs + 1] = ' bold="true"'
  end
  if opts.italic then
    attrs[#attrs + 1] = ' italic="true"'
  end
  if opts.underline then
    attrs[#attrs + 1] = ' underline="single"'
  end
  attrs[#attrs + 1] = '/>'
  return table.concat(attrs)
end

local function gen_gtksourceview(p, variant, _term, appearance)
  local id = appearance.slug .. '-' .. variant
  local name = variant_name(appearance, variant)
  local description = appearance.gtk_description and appearance.gtk_description:format(variant)
    or appearance.display_name .. ' ' .. variant .. ' theme'
  local profile = role_profile(p, variant, appearance)
  local headings = heading_colors(p, profile)

  -- name -> style options; ordered for readable output
  local styles = {
    -- Global editor UI
    { 'text', { fg = p.fg0, bg = p.bg3 } },
    { 'selection', { bg = p.sel } },
    { 'selection-unfocused', { bg = p.bg4 } },
    { 'cursor', { fg = p.accent } },
    { 'secondary-cursor', { fg = p.fg2 } },
    { 'current-line', { bg = p.bg4 } },
    { 'current-line-number', { fg = p.fg2, bg = p.bg4 } },
    { 'line-numbers', { fg = p.line_nr, bg = p.bg2 } },
    { 'line-numbers-border', { bg = p.bg5 } },
    { 'draw-spaces', { fg = p.fg3 } },
    { 'background-pattern', { bg = p.bg2 } },
    { 'right-margin', { fg = p.fg3, bg = p.fg3 } },
    { 'bracket-match', { fg = p.accent, bg = p.match, bold = true } },
    { 'bracket-mismatch', { fg = p.red, bold = true } },
    { 'search-match', { fg = p.fg0, bg = p.match } },
    -- Default syntax defs (languages map their tokens onto these)
    { 'def:comment', { fg = p.comment, italic = true } },
    { 'def:shebang', { fg = p.comment, italic = true } },
    { 'def:doc-comment', { fg = p.comment, italic = true } },
    { 'def:doc-comment-element', { fg = p.comment, italic = true } },
    { 'def:constant', { fg = p.purple } },
    { 'def:special-constant', { fg = p.purple } },
    { 'def:number', { fg = p.orange } },
    { 'def:decimal', { fg = p.orange } },
    { 'def:base-n-integer', { fg = p.orange } },
    { 'def:floating-point', { fg = p.orange } },
    { 'def:complex', { fg = p.orange } },
    { 'def:boolean', { fg = p.orange } },
    { 'def:character', { fg = p.green } },
    { 'def:string', { fg = p.green } },
    { 'def:special-char', { fg = p.purple } },
    { 'def:identifier', { fg = p.fg0 } },
    { 'def:function', { fg = p.accent } },
    { 'def:builtin', { fg = p.blue } },
    { 'def:keyword', { fg = p.accent2 } },
    { 'def:statement', { fg = p.accent2 } },
    { 'def:type', { fg = p.blue } },
    { 'def:operator', { fg = p.fg1 } },
    { 'def:preprocessor', { fg = p.purple } },
    { 'def:error', { fg = p.red, bold = true } },
    { 'def:warning', { fg = p.yellow } },
    { 'def:note', { fg = p.blue, bold = true } },
    { 'def:net-address', { fg = p.blue, underline = true } },
    -- Markup (Markdown, etc.)
    { 'def:heading', { fg = headings[1], bold = true } },
    { 'def:heading0', { fg = headings[1], bold = true } },
    { 'def:heading1', { fg = headings[1], bold = true } },
    { 'def:heading2', { fg = headings[2], bold = true } },
    { 'def:heading3', { fg = headings[3], bold = true } },
    { 'def:heading4', { fg = headings[4], bold = true } },
    { 'def:heading5', { fg = headings[5], bold = true } },
    { 'def:heading6', { fg = headings[6], bold = true } },
    { 'def:thematic-break', { fg = p.fg2, bold = true } },
    { 'def:preformatted-section', { fg = p.fg0, bg = p.bg2 } },
    { 'def:link-destination', { fg = p.blue, underline = true } },
    { 'def:link-text', { fg = p.blue } },
    { 'def:link-symbol', { fg = p.accent2 } },
    { 'def:list-marker', { fg = p.accent2 } },
    { 'def:strong-emphasis', { bold = true } },
    { 'def:emphasis', { italic = true } },
    { 'def:inline-code', { fg = p.green } },
    { 'def:underlined', { underline = true } },
    { 'def:deletion', { fg = p.red } },
    { 'def:insertion', { fg = p.green } },
    -- Diff language
    { 'diff:added-line', { fg = p.green } },
    { 'diff:removed-line', { fg = p.red } },
    { 'diff:changed-line', { fg = p.yellow } },
    { 'diff:location', { fg = p.blue } },
    { 'diff:diff-file', { fg = p.accent, bold = true } },
    { 'diff:special-case', { fg = p.purple } },
  }

  if profile then
    local r = profile.syntax
    local literal = { fg = r.literal.fg }
    local number = { fg = (r.number or r.literal).fg }
    local link = { fg = r.link.fg }
    local profile_styles = {
      ['def:constant'] = literal,
      ['def:special-constant'] = literal,
      ['def:number'] = number,
      ['def:decimal'] = number,
      ['def:base-n-integer'] = number,
      ['def:floating-point'] = number,
      ['def:complex'] = number,
      ['def:boolean'] = number,
      ['def:character'] = literal,
      ['def:string'] = literal,
      ['def:special-char'] = literal,
      ['def:function'] = { fg = r.definition.fg },
      ['def:builtin'] = { fg = r.builtin.fg },
      ['def:type'] = { fg = r.type.fg },
      ['def:operator'] = { fg = r.operator.fg },
      ['def:preprocessor'] = { fg = r.control.fg },
      ['def:keyword'] = { fg = r.control.fg },
      ['def:statement'] = { fg = r.control.fg },
      ['def:inline-code'] = literal,
      ['def:list-marker'] = { fg = r.control.fg },
      ['def:net-address'] = link,
      ['def:link-destination'] = link,
      ['def:link-text'] = link,
    }
    for _, style in ipairs(styles) do
      style[2] = profile_styles[style[1]] or style[2]
    end
  end

  for _, style in ipairs(styles) do
    style[2] = decorated_options(style[2], 'gtk', style[1])
  end

  local lines = {
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!-- Generated by token colorscheme. Do not edit manually. -->',
    '<style-scheme id="' .. id .. '" name="' .. name .. '" version="1.0">',
    '    <author>Generated by token colorscheme</author>',
    '    <description>' .. description .. '</description>',
  }
  for _, s in ipairs(styles) do
    lines[#lines + 1] = gtk_style(s[1], s[2])
  end
  lines[#lines + 1] = '</style-scheme>'
  lines[#lines + 1] = ''

  return {
    path = 'contrib/gtksourceview/' .. appearance.slug .. '-' .. variant .. '.xml',
    content = table.concat(lines, '\n'),
  }
end

-- ---------------------------------------------------------------------------
-- Blink Shell (HTerm JavaScript theme)
-- ---------------------------------------------------------------------------

local function blink_rgba(hex, alpha)
  local h = strip(hex)
  local r = tonumber(h:sub(1, 2), 16)
  local g = tonumber(h:sub(3, 4), 16)
  local b = tonumber(h:sub(5, 6), 16)
  return string.format('rgba(%d, %d, %d, %.1f)', r, g, b, alpha)
end

local function gen_blink(p, variant, term, appearance)
  local palette = {}
  for i = 0, 15 do
    palette[#palette + 1] = "  '" .. term[i] .. "',"
  end

  local content = table.concat({
    '// Generated by token colorscheme. Do not edit manually.',
    '',
    "t.prefs_.set('color-palette-overrides', [",
    table.concat(palette, '\n'),
    ']);',
    "t.prefs_.set('foreground-color', '" .. p.fg0 .. "');",
    "t.prefs_.set('background-color', '" .. p.bg3 .. "');",
    "t.prefs_.set('cursor-color', '" .. blink_rgba(p.accent, 0.5) .. "');",
    '',
  }, '\n')

  return { path = 'contrib/blink/' .. appearance.slug .. '-' .. variant .. '.js', content = content }
end

-- ---------------------------------------------------------------------------
-- delta (.gitconfig)
-- ---------------------------------------------------------------------------

-- Background for whole added and deleted diff lines, shared by delta and tuicr.
local function diff_line_bg(p, variant)
  if variant == 'dark' then
    return p.diff_add_inline, p.diff_del_inline
  end
  return p.diff_add, p.diff_del
end

local function gen_delta(dark, light, _dark_term, _light_term, appearance)
  local function section(p, variant)
    local is_dark = variant == 'dark'
    local base_add, base_del = diff_line_bg(p, variant)
    local emph_del = is_dark and p.diff_del_strong or p.diff_del_inline
    local emph_add = is_dark and p.diff_add_strong or p.diff_add_inline
    local lines = {
      '[delta "' .. appearance.slug .. '-' .. variant .. '"]',
      '\t' .. (is_dark and 'dark' or 'light') .. ' = true',
      '\tsyntax-theme = ' .. appearance.slug .. '-' .. variant,
      '\tblame-palette = "' .. p.bg1 .. ' ' .. p.bg2 .. ' ' .. p.bg3 .. ' ' .. p.bg4 .. ' ' .. p.bg5 .. '"',
      '\tcommit-decoration-style = "' .. p.fg3 .. '" bold box ul',
      '\tfile-style = "' .. p.fg0 .. '"',
      '\tfile-decoration-style = "' .. p.fg3 .. '"',
      '\thunk-header-style = file line-number syntax',
      '\thunk-header-decoration-style = "' .. p.fg3 .. '" box ul',
      '\thunk-header-file-style = bold',
      '\thunk-header-line-number-style = bold "' .. p.fg2 .. '"',
      '\tmerge-conflict-ours-diff-header-style = bold "' .. p.fg2 .. '"',
      '\tmerge-conflict-ours-diff-header-decoration-style = "' .. p.fg3 .. '" box',
      '\tmerge-conflict-theirs-diff-header-style = bold "' .. p.fg2 .. '"',
      '\tmerge-conflict-theirs-diff-header-decoration-style = "' .. p.fg3 .. '" box',
      '\tline-numbers-left-style = "' .. p.fg3 .. '"',
      '\tline-numbers-right-style = "' .. p.fg3 .. '"',
      '\tline-numbers-minus-style = bold "' .. p.red .. '"',
      '\tline-numbers-plus-style = bold "' .. p.green .. '"',
      '\tline-numbers-zero-style = "' .. p.fg2 .. '"',
      '\tminus-style = syntax "' .. base_del .. '"',
      '\tminus-non-emph-style = syntax "' .. base_del .. '"',
      '\tminus-emph-style = bold "' .. p.fg0 .. '" "' .. emph_del .. '"',
      '\tminus-empty-line-marker-style = syntax "' .. base_del .. '"',
      '\tplus-style = syntax "' .. base_add .. '"',
      '\tplus-non-emph-style = syntax "' .. base_add .. '"',
      '\tplus-emph-style = bold "' .. p.fg0 .. '" "' .. emph_add .. '"',
      '\tplus-empty-line-marker-style = syntax "' .. base_add .. '"',
      '\tmap-styles = "bold purple => syntax \''
        .. (is_dark and p.diff_text or p.diff_change)
        .. "', bold cyan => syntax '"
        .. (is_dark and p.diff_text or p.diff_change)
        .. '\'"',
    }
    return table.concat(lines, '\n')
  end

  local content = table.concat({
    '# Generated by token colorscheme. Do not edit manually.',
    '# Include this file from ~/.gitconfig, then enable one of these named delta features:',
    '#   [delta]',
    '#     features = ' .. appearance.slug .. '-dark',
    '',
    section(dark, 'dark'),
    '',
    section(light, 'light'),
    '',
  }, '\n')

  return { path = 'contrib/delta/' .. appearance.slug .. '.gitconfig', content = content }
end

-- ---------------------------------------------------------------------------
-- fish (.theme)
-- ---------------------------------------------------------------------------

local function fish_theme_lines(p, variant, appearance)
  local s = strip
  local profile = role_profile(p, variant, appearance)
  local r = profile and profile.syntax
  return {
    'fish_color_normal ' .. s(p.fg0),
    'fish_color_command ' .. s(r and r.call.fg or p.blue),
    'fish_color_keyword ' .. s(r and r.control.fg or p.accent2) .. ' --bold',
    'fish_color_quote ' .. s(r and r.literal.fg or p.green),
    'fish_color_redirection ' .. s(r and r.operator.fg or p.purple),
    'fish_color_end ' .. s(p.comment),
    'fish_color_error ' .. s(p.red),
    'fish_color_param ' .. s(p.fg1),
    'fish_color_comment ' .. s(p.comment) .. ' --italics',
    'fish_color_selection --reverse',
    'fish_color_operator ' .. s(r and r.operator.fg or p.accent),
    'fish_color_escape ' .. s(r and r.special.fg or p.purple),
    'fish_color_autosuggestion ' .. s(p.line_nr),
    'fish_color_cwd ' .. s(p.blue),
    'fish_color_cwd_root ' .. s(p.red),
    'fish_color_user ' .. s(p.green),
    'fish_color_host ' .. s(p.blue),
    'fish_color_host_remote ' .. s(p.accent2),
    'fish_color_status ' .. s(p.red),
    'fish_color_cancel ' .. s(p.red),
    'fish_color_search_match --background=' .. s(p.match),
    'fish_color_history_current ' .. s(p.accent),
    'fish_color_valid_path --underline',
    '',
    '# Pager',
    'fish_pager_color_progress ' .. s(p.accent),
    'fish_pager_color_prefix ' .. s(p.accent) .. ' --bold',
    'fish_pager_color_completion ' .. s(p.fg0),
    'fish_pager_color_description ' .. s(p.fg2),
    'fish_pager_color_selected_background --background=' .. s(p.sel),
    'fish_pager_color_selected_prefix ' .. s(p.accent) .. ' --bold',
    'fish_pager_color_selected_completion ' .. s(p.fg0),
    'fish_pager_color_selected_description ' .. s(p.fg2),
  }
end

local function gen_fish(dark, light, _dark_term, _light_term, appearance)
  local function add_variant(lines, name, p)
    lines[#lines + 1] = '[' .. name .. ']'
    lines[#lines + 1] = '# preferred_background: ' .. strip(p.bg3)
    extend_lines(lines, fish_theme_lines(p, p == light and 'light' or 'dark', appearance))
    lines[#lines + 1] = ''
  end

  local lines = {
    '# Generated by token colorscheme. Do not edit manually.',
    "# name: '" .. appearance.slug .. "'",
    '',
  }

  add_variant(lines, 'dark', dark)
  add_variant(lines, 'light', light)
  add_variant(lines, 'unknown', dark)

  return { path = 'contrib/fish/' .. appearance.slug .. '.theme', content = table.concat(lines, '\n') }
end

-- ---------------------------------------------------------------------------
-- fzf (fish script)
-- ---------------------------------------------------------------------------

-- Every fzf 0.75 color name Token sets, as { name, palette key }, shared by the
-- fish, zsh and fzf-tab outputs. The names fzf-lua maps use the palette key of
-- the matching FzfLuaFzf* group, and tests/headless.lua checks that. The names
-- left out inherit from a name set here (list-*, preview-*, input-*, header-*
-- and footer-* variants, selected-*, ghost, disabled, gap-line) or only take
-- attributes (nth, nomatch).
local fzf_colors = {
  { 'fg', 'fg0' },
  { 'bg', 'bg3' },
  { 'hl', 'accent' },
  { 'fg+', 'fg0' },
  { 'bg+', 'sel' },
  { 'hl+', 'accent' },
  { 'gutter', 'bg3' },
  { 'query', 'fg0', 'regular' },
  { 'info', 'fg2' },
  { 'border', 'fg3' },
  { 'separator', 'fg3' },
  { 'scrollbar', 'fg3' },
  { 'label', 'accent' },
  { 'prompt', 'accent' },
  { 'pointer', 'accent' },
  { 'marker', 'green' },
  { 'spinner', 'accent' },
  { 'header', 'fg2' },
  { 'footer', 'fg2' },
}

-- Striped rows are opt-in: alt-bg turns stripes on in fzf, so these colors stay
-- out of the applied options. The stripe only covers the item text unless fzf
-- runs with --highlight-line. bg4 is Neovim's CursorLine and lies between the
-- list background (bg3) and the current line (sel) in every appearance.
local fzf_stripe_colors = {
  { 'alt-bg', 'bg4' },
  { 'alt-gutter', 'bg4' },
}

-- One '--color=a:#x,b:#y,...' argument for each run of per_line entries. An
-- optional third field adds an attribute, as in 'query:#x:regular'.
local function fzf_color_args(p, entries, per_line)
  local args = {}
  for i = 1, #entries, per_line do
    local parts = {}
    for j = i, math.min(i + per_line - 1, #entries) do
      parts[#parts + 1] = entries[j][1] .. ':' .. p[entries[j][2]] .. (entries[j][3] and ':' .. entries[j][3] or '')
    end
    args[#args + 1] = '--color=' .. table.concat(parts, ',')
  end
  return args
end

-- The fzf-tab fzf-flags zstyle, one quoted --color argument per line.
local function fzf_tab_flags(p)
  local lines = { "zstyle ':fzf-tab:*' fzf-flags \\" }
  local args = fzf_color_args(p, fzf_colors, 3)
  for i, arg in ipairs(args) do
    lines[#lines + 1] = "  '" .. arg .. "'" .. (i < #args and ' \\' or '')
  end
  return table.concat(lines, '\n')
end

local function gen_fzf(p, variant, _term, appearance)
  local lines = {
    '# Generated by token colorscheme. Do not edit manually.',
    '# Source this file from config.fish to append token colors to FZF_DEFAULT_OPTS.',
    '# _FZF_THEME_STRIPE_OPTS holds the opt-in striped-row colors and is not applied.',
    '# To stripe rows, append it with --highlight-line (the stripe only covers the text without it):',
    '#   set -gx FZF_DEFAULT_OPTS $FZF_DEFAULT_OPTS $_FZF_THEME_STRIPE_OPTS --highlight-line',
    '',
    "set -g _FZF_THEME_STRIPE_OPTS '" .. fzf_color_args(p, fzf_stripe_colors, #fzf_stripe_colors)[1] .. "'",
    '',
    'set -gx FZF_DEFAULT_OPTS (string join " " -- \\',
    '  $FZF_DEFAULT_OPTS \\',
  }
  local args = fzf_color_args(p, fzf_colors, 3)
  for i, arg in ipairs(args) do
    lines[#lines + 1] = "  '" .. arg .. "'" .. (i < #args and ' \\' or ')')
  end
  lines[#lines + 1] = ''
  local content = table.concat(lines, '\n')

  return { path = 'contrib/fzf/' .. appearance.slug .. '-' .. variant .. '.fish', content = content }
end

local function gen_fzf_zsh(p, variant, _term, appearance)
  local lines = {
    '# Generated by token colorscheme. Do not edit manually.',
    '# Source this file from your .zshrc to append token colors to FZF_DEFAULT_OPTS.',
    '# _FZF_THEME_STRIPE_OPTS holds the opt-in striped-row colors and is not applied.',
    '# To stripe rows, append it with --highlight-line (the stripe only covers the text without it):',
    '#   FZF_DEFAULT_OPTS="${FZF_DEFAULT_OPTS} ${_FZF_THEME_STRIPE_OPTS} --highlight-line"',
    '',
    'export _FZF_THEME_STRIPE_OPTS="' .. fzf_color_args(p, fzf_stripe_colors, #fzf_stripe_colors)[1] .. '"',
    '',
    'export _FZF_THEME_OPTS="\\',
  }
  local args = fzf_color_args(p, fzf_colors, 3)
  for i, arg in ipairs(args) do
    lines[#lines + 1] = arg .. (i < #args and ' \\' or '')
  end
  lines[#lines + 1] = '"'
  lines[#lines + 1] = 'export FZF_DEFAULT_OPTS="${FZF_DEFAULT_OPTS:+${FZF_DEFAULT_OPTS} }${_FZF_THEME_OPTS}"'
  lines[#lines + 1] = ''
  local content = table.concat(lines, '\n')

  return { path = 'contrib/fzf/' .. appearance.slug .. '-' .. variant .. '.zsh', content = content }
end

-- ---------------------------------------------------------------------------
-- ghostty (config fragment)
-- ---------------------------------------------------------------------------

local function gen_ghostty(p, variant, term, appearance)
  local lines = {
    '# Generated by token colorscheme. Do not edit manually.',
    '',
    'background = ' .. p.bg3,
    'foreground = ' .. p.fg0,
    'cursor-color = ' .. p.accent,
    'cursor-text = ' .. p.bg3,
    'selection-background = ' .. p.sel,
    'selection-foreground = ' .. p.fg0,
    '',
  }
  for i = 0, 15 do
    lines[#lines + 1] = 'palette = ' .. i .. '=' .. term[i]
  end
  lines[#lines + 1] = ''

  return { path = 'contrib/ghostty/' .. appearance.slug .. '-' .. variant, content = table.concat(lines, '\n') }
end

local function gen_pi(p, variant, appearance)
  local profile = role_profile(p, variant, appearance)
  local r = profile and profile.syntax
  local theme = json_object({
    { '$schema', lib.pi_schema_url },
    { 'name', appearance.slug .. '-' .. variant },
    {
      'vars',
      json_object({
        { 'bg0', p.bg0 },
        { 'bg1', p.bg1 },
        { 'bg2', p.bg2 },
        { 'bg3', p.bg3 },
        { 'bg4', p.bg4 },
        { 'bg5', p.bg5 },
        { 'fg0', p.fg0 },
        { 'fg1', p.fg1 },
        { 'fg2', p.fg2 },
        { 'fg3', p.fg3 },
        { 'comment', p.comment },
        { 'accent', p.accent },
        { 'accent2', p.accent2 },
        { 'blue', p.blue },
        { 'green', p.green },
        { 'red', p.red },
        { 'yellow', p.yellow },
        { 'purple', p.purple },
        { 'cyan', p.cyan },
        { 'orange', p.orange },
        { 'selection', p.sel },
        { 'diffAdd', p.diff_add },
        { 'diffDel', p.diff_del },
      }),
    },
    {
      'colors',
      json_object({
        { 'accent', 'accent' },
        { 'border', 'fg3' },
        { 'borderAccent', 'accent' },
        { 'borderMuted', 'bg5' },
        { 'success', 'green' },
        { 'error', 'red' },
        { 'warning', 'yellow' },
        { 'muted', 'fg2' },
        { 'dim', 'fg3' },
        { 'text', 'fg0' },
        { 'thinkingText', 'fg2' },
        { 'selectedBg', 'selection' },
        { 'userMessageBg', 'bg4' },
        { 'userMessageText', 'fg0' },
        { 'customMessageBg', 'bg5' },
        { 'customMessageText', 'fg0' },
        { 'customMessageLabel', 'purple' },
        { 'toolPendingBg', 'bg2' },
        { 'toolSuccessBg', 'diffAdd' },
        { 'toolErrorBg', 'diffDel' },
        { 'toolTitle', 'fg0' },
        { 'toolOutput', 'fg2' },
        { 'mdHeading', profile and profile.headings[1] or 'accent' },
        { 'mdLink', r and r.link.fg or 'blue' },
        { 'mdLinkUrl', r and r.link.fg or 'blue' },
        { 'mdCode', r and r.literal.fg or 'green' },
        { 'mdCodeBlock', r and r.literal.fg or 'green' },
        { 'mdCodeBlockBorder', 'fg3' },
        { 'mdQuote', r and r.quote.fg or 'fg2' },
        { 'mdQuoteBorder', 'fg3' },
        { 'mdHr', 'fg3' },
        { 'mdListBullet', r and r.control.fg or 'accent2' },
        { 'toolDiffAdded', 'green' },
        { 'toolDiffRemoved', 'red' },
        { 'toolDiffContext', 'fg2' },
        { 'syntaxComment', r and r.comment.fg or 'comment' },
        { 'syntaxKeyword', r and r.control.fg or 'accent2' },
        { 'syntaxFunction', r and r.definition.fg or 'accent' },
        { 'syntaxVariable', r and r.variable.fg or 'fg0' },
        { 'syntaxString', r and r.literal.fg or 'green' },
        { 'syntaxNumber', r and (r.number or r.literal).fg or 'orange' },
        { 'syntaxType', r and r.type.fg or 'blue' },
        { 'syntaxOperator', r and r.operator.fg or 'fg1' },
        { 'syntaxPunctuation', r and r.punctuation.fg or 'comment' },
        { 'thinkingOff', 'fg3' },
        { 'thinkingMinimal', 'fg3' },
        { 'thinkingLow', 'blue' },
        { 'thinkingMedium', 'cyan' },
        { 'thinkingHigh', 'purple' },
        { 'thinkingXhigh', 'accent' },
        { 'thinkingMax', 'accent' },
        { 'bashMode', 'green' },
      }),
    },
    {
      'export',
      json_object({
        { 'pageBg', p.bg0 },
        { 'cardBg', p.bg2 },
        { 'infoBg', p.diff_change },
      }),
    },
  })

  return {
    path = 'contrib/pi/' .. appearance.slug .. '-' .. variant .. '.json',
    content = json_encode(theme) .. '\n',
  }
end

-- ---------------------------------------------------------------------------
-- Herdr (paired config fragment)
-- ---------------------------------------------------------------------------

local function herdr_blend(fg, bg, weight)
  local channels = {}
  for i = 2, 6, 2 do
    local foreground = tonumber(fg:sub(i, i + 1), 16)
    local background = tonumber(bg:sub(i, i + 1), 16)
    channels[#channels + 1] = math.floor(background + (foreground - background) * weight + 0.5)
  end
  return string.format('#%02x%02x%02x', unpack(channels))
end

local function herdr_theme_lines(p, variant)
  -- Herdr shares these tokens between pane borders and other UI details.
  -- Quiet inactive frames most, retaining a stronger focus cue in light mode.
  local light = variant == 'light'
  local colors = {
    { 'accent', herdr_blend(p.accent, p.bg3, light and 0.85 or 0.70) },
    { 'panel_bg', p.bg1 },
    { 'sidebar_bg', p.bg1 },
    { 'active_row_bg', p.bg3 },
    { 'selection_bg', p.sel },
    { 'surface0', p.bg4 },
    { 'surface1', p.bg5 },
    { 'surface_dim', p.bg2 },
    { 'overlay0', herdr_blend(p.fg3, p.bg3, light and 0.35 or 0.45) },
    { 'overlay1', p.fg2 },
    { 'text', p.fg0 },
    { 'subtext0', p.fg1 },
    { 'mauve', p.purple },
    { 'green', p.green },
    { 'yellow', p.yellow },
    { 'red', p.red },
    { 'blue', p.blue },
    { 'teal', p.cyan },
    { 'peach', p.accent2 },
  }
  local lines = {}
  for _, color in ipairs(colors) do
    lines[#lines + 1] = color[1] .. ' = "' .. color[2] .. '"'
  end
  return lines
end

local function gen_herdr(dark, light, appearance)
  local lines = {
    '# Generated by token colorscheme. Do not edit manually.',
    '# Requires Herdr 0.9.0 or newer.',
    '',
    '[theme]',
    'name = "terminal"',
    'auto_switch = true',
    'dark_name = "terminal"',
    'light_name = "terminal"',
    '',
    '[theme.custom.dark]',
  }
  extend_lines(lines, herdr_theme_lines(dark, 'dark'))
  lines[#lines + 1] = ''
  lines[#lines + 1] = '[theme.custom.light]'
  extend_lines(lines, herdr_theme_lines(light, 'light'))
  lines[#lines + 1] = ''

  return {
    path = 'contrib/herdr/' .. appearance.slug .. '.toml',
    content = table.concat(lines, '\n'),
  }
end

-- ---------------------------------------------------------------------------
-- kitty (.conf fragment)
-- ---------------------------------------------------------------------------

local function gen_kitty(p, variant, term, appearance)
  local lines = {
    '# Generated by token colorscheme. Do not edit manually.',
    '',
    'background ' .. p.bg3,
    'foreground ' .. p.fg0,
    'cursor ' .. p.accent,
    'cursor_text_color ' .. p.bg3,
    'selection_background ' .. p.sel,
    'selection_foreground ' .. p.fg0,
    'url_color ' .. p.blue,
    '',
  }
  for i = 0, 15 do
    lines[#lines + 1] = 'color' .. i .. ' ' .. term[i]
  end
  lines[#lines + 1] = ''

  return {
    path = 'contrib/kitty/' .. appearance.slug .. '-' .. variant .. '.conf',
    content = table.concat(lines, '\n'),
  }
end

-- ---------------------------------------------------------------------------
-- iTerm2 (.itermcolors)
-- ---------------------------------------------------------------------------

local function iterm2_component(hex, offset)
  return string.format('%.6f', tonumber(strip(hex):sub(offset, offset + 1), 16) / 255)
end

local function iterm2_color_entry(name, hex)
  return table.concat({
    '    <key>' .. xml_escape(name) .. '</key>',
    '    <dict>',
    '      <key>Alpha Component</key>',
    '      <real>1</real>',
    '      <key>Blue Component</key>',
    '      <real>' .. iterm2_component(hex, 5) .. '</real>',
    '      <key>Color Space</key>',
    '      <string>sRGB</string>',
    '      <key>Green Component</key>',
    '      <real>' .. iterm2_component(hex, 3) .. '</real>',
    '      <key>Red Component</key>',
    '      <real>' .. iterm2_component(hex, 1) .. '</real>',
    '    </dict>',
  }, '\n')
end

local function gen_iterm2(p, variant, term, appearance)
  local entries = {
    iterm2_color_entry('Background Color', p.bg3),
    iterm2_color_entry('Foreground Color', p.fg0),
    iterm2_color_entry('Bold Color', p.fg0),
    iterm2_color_entry('Cursor Color', p.accent),
    iterm2_color_entry('Cursor Text Color', p.bg3),
    iterm2_color_entry('Selection Color', p.sel),
    iterm2_color_entry('Selected Text Color', p.fg0),
    iterm2_color_entry('Link Color', p.blue),
  }

  for i = 0, 15 do
    entries[#entries + 1] = iterm2_color_entry('Ansi ' .. i .. ' Color', term[i])
  end

  local content = table.concat({
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<!-- Generated by token colorscheme. Do not edit manually. -->',
    '<plist version="1.0">',
    '  <dict>',
    table.concat(entries, '\n'),
    '  </dict>',
    '</plist>',
    '',
  }, '\n')

  return { path = 'contrib/iterm2/' .. appearance.slug .. '-' .. variant .. '.itermcolors', content = content }
end

-- ---------------------------------------------------------------------------
-- Apple Terminal (.terminal)
-- ---------------------------------------------------------------------------

local apple_terminal_ansi_keys = {
  'ANSIBlackColor',
  'ANSIRedColor',
  'ANSIGreenColor',
  'ANSIYellowColor',
  'ANSIBlueColor',
  'ANSIMagentaColor',
  'ANSICyanColor',
  'ANSIWhiteColor',
  'ANSIBrightBlackColor',
  'ANSIBrightRedColor',
  'ANSIBrightGreenColor',
  'ANSIBrightYellowColor',
  'ANSIBrightBlueColor',
  'ANSIBrightMagentaColor',
  'ANSIBrightCyanColor',
  'ANSIBrightWhiteColor',
}

local function apple_terminal_color(lines, key, hex)
  lines[#lines + 1] = '    <key>' .. key .. '</key>'
  lines[#lines + 1] = '    <data>' .. ns_color_archive(hex) .. '</data>'
end

local function gen_apple_terminal(p, variant, term, appearance)
  local lines = {
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<!-- Generated by token colorscheme. Do not edit manually. -->',
    '<plist version="1.0">',
    '  <dict>',
  }

  for index, key in ipairs(apple_terminal_ansi_keys) do
    apple_terminal_color(lines, key, term[index - 1])
  end
  apple_terminal_color(lines, 'BackgroundColor', p.bg3)
  apple_terminal_color(lines, 'TextColor', p.fg0)
  apple_terminal_color(lines, 'TextBoldColor', p.fg0)
  apple_terminal_color(lines, 'CursorColor', p.accent)
  apple_terminal_color(lines, 'SelectionColor', p.sel)

  -- Terminal.app has no cursor text colour key and paints the glyph on top of
  -- the cursor fill in the normal text colour, so a block cursor in accent
  -- hides the character under it. Type 1 is an underline, which keeps the cursor in
  -- the palette's own colour and the character readable. Terminal also has no
  -- selection text or link colour.
  lines[#lines + 1] = '    <key>CursorType</key>'
  lines[#lines + 1] = '    <integer>1</integer>'
  lines[#lines + 1] = '    <key>ProfileCurrentVersion</key>'
  lines[#lines + 1] = '    <real>2.09</real>'
  -- Terminal names an imported profile after the file, not after this key, so
  -- the two are kept identical: the key only matters if the dict is merged into
  -- com.apple.Terminal.plist directly.
  lines[#lines + 1] = '    <key>name</key>'
  lines[#lines + 1] = '    <string>' .. appearance.slug .. '-' .. variant .. '</string>'
  lines[#lines + 1] = '    <key>type</key>'
  lines[#lines + 1] = '    <string>Window Settings</string>'
  lines[#lines + 1] = '  </dict>'
  lines[#lines + 1] = '</plist>'
  lines[#lines + 1] = ''

  return {
    path = 'contrib/apple-terminal/' .. appearance.slug .. '-' .. variant .. '.terminal',
    content = table.concat(lines, '\n'),
  }
end

-- ---------------------------------------------------------------------------
-- Xcode (.xccolortheme)
-- ---------------------------------------------------------------------------

local function xcode_rgba(hex, alpha)
  local value = strip(hex)
  local r = tonumber(value:sub(1, 2), 16) / 255
  local g = tonumber(value:sub(3, 4), 16) / 255
  local b = tonumber(value:sub(5, 6), 16) / 255
  return string.format('%.6f %.6f %.6f %g', r, g, b, alpha or 1)
end

local function xcode_entry(lines, key, value, indent)
  indent = indent or '    '
  lines[#lines + 1] = indent .. '<key>' .. key .. '</key>'
  lines[#lines + 1] = indent .. '<string>' .. value .. '</string>'
end

local function xcode_font(name, regular_font)
  local role = typography.role('xcode', name)
  if not role then
    return regular_font
  end
  local attributes = typography.attributes(role)
  if attributes.bold then
    return 'SFMono-Bold - 12.0'
  end
  if attributes.italic then
    return 'SFMono-RegularItalic - 12.0'
  end
  return regular_font
end

local function xcode_system_font(name, size)
  local attributes = typography.attributes(typography.role('xcode', name))
  local family = attributes.bold and '.AppleSystemUIFontBold' or '.AppleSystemUIFont'
  if attributes.italic then
    family = family .. 'Italic'
  end
  return family .. ' - ' .. size
end

local function gen_xcode(p, variant, _term, appearance)
  local profile = role_profile(p, variant, appearance)
  local headings = heading_colors(p, profile)
  local lines = {
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<!-- Generated by token colorscheme for Xcode 26.6. Do not edit manually. -->',
    '<plist version="1.0">',
    '  <dict>',
  }

  local console_entries = {
    { 'DVTConsoleDebuggerInputTextColor', xcode_rgba(p.fg0) },
    { 'DVTConsoleDebuggerInputTextFont', 'SFMono-Regular - 12.0' },
    { 'DVTConsoleDebuggerOutputTextColor', xcode_rgba(p.fg0) },
    { 'DVTConsoleDebuggerOutputTextFont', 'SFMono-Regular - 12.0' },
    { 'DVTConsoleDebuggerPromptTextColor', xcode_rgba(p.green) },
    { 'DVTConsoleDebuggerPromptTextFont', 'SFMono-Regular - 12.0' },
    { 'DVTConsoleExectuableInputTextColor', xcode_rgba(p.fg0) },
    { 'DVTConsoleExectuableInputTextFont', 'SFMono-Regular - 12.0' },
    { 'DVTConsoleExectuableOutputTextColor', xcode_rgba(p.fg0) },
    { 'DVTConsoleExectuableOutputTextFont', 'SFMono-Regular - 12.0' },
    { 'DVTConsoleTextBackgroundColor', xcode_rgba(p.bg3) },
    { 'DVTConsoleTextInsertionPointColor', xcode_rgba(p.accent) },
    { 'DVTConsoleTextSelectionColor', xcode_rgba(p.sel) },
  }
  for _, entry in ipairs(console_entries) do
    xcode_entry(lines, entry[1], entry[2])
  end

  lines[#lines + 1] = '    <key>DVTFontAndColorVersion</key>'
  lines[#lines + 1] = '    <integer>1</integer>'
  lines[#lines + 1] = '    <key>DVTLineSpacing</key>'
  lines[#lines + 1] = '    <real>1.100000023841858</real>'

  local markup_entries = {
    { 'DVTMarkupTextBackgroundColor', xcode_rgba(p.bg2) },
    { 'DVTMarkupTextBorderColor', xcode_rgba(p.bg4) },
    { 'DVTMarkupTextCodeFont', 'SFMono-Regular - 10.0' },
    { 'DVTMarkupTextEmphasisColor', xcode_rgba(p.fg0) },
    { 'DVTMarkupTextEmphasisFont', '.AppleSystemUIFontItalic - 10.0' },
    {
      'DVTMarkupTextInlineCodeColor',
      xcode_rgba(profile and profile.syntax.literal.fg or p.fg1, 0.7),
    },
    { 'DVTMarkupTextLinkColor', xcode_rgba(profile and profile.syntax.link.fg or p.blue) },
    { 'DVTMarkupTextLinkFont', '.AppleSystemUIFont - 10.0' },
    { 'DVTMarkupTextNormalColor', xcode_rgba(p.fg0) },
    { 'DVTMarkupTextNormalFont', '.AppleSystemUIFont - 10.0' },
    { 'DVTMarkupTextOtherHeadingColor', xcode_rgba(headings[3]) },
    { 'DVTMarkupTextOtherHeadingFont', xcode_system_font('DVTMarkupTextOtherHeadingFont', '14.0') },
    { 'DVTMarkupTextPrimaryHeadingColor', xcode_rgba(headings[1]) },
    { 'DVTMarkupTextPrimaryHeadingFont', xcode_system_font('DVTMarkupTextPrimaryHeadingFont', '24.0') },
    { 'DVTMarkupTextSecondaryHeadingColor', xcode_rgba(headings[2]) },
    { 'DVTMarkupTextSecondaryHeadingFont', xcode_system_font('DVTMarkupTextSecondaryHeadingFont', '18.0') },
    { 'DVTMarkupTextStrongColor', xcode_rgba(p.fg0) },
    { 'DVTMarkupTextStrongFont', '.AppleSystemUIFontBold - 10.0' },
  }
  for _, entry in ipairs(markup_entries) do
    xcode_entry(lines, entry[1], entry[2])
  end

  local marker_entries = {
    { 'DVTScrollbarMarkerAnalyzerColor', p.cyan },
    { 'DVTScrollbarMarkerBreakpointColor', p.blue },
    { 'DVTScrollbarMarkerDiffColor', p.yellow },
    { 'DVTScrollbarMarkerDiffConflictColor', p.red },
    { 'DVTScrollbarMarkerErrorColor', p.red },
    { 'DVTScrollbarMarkerRuntimeIssueColor', p.purple },
    { 'DVTScrollbarMarkerWarningColor', p.yellow },
  }
  for _, entry in ipairs(marker_entries) do
    xcode_entry(lines, entry[1], xcode_rgba(entry[2]))
  end

  local source_entries = {
    { 'DVTSourceTextBackground', p.bg3 },
    { 'DVTSourceTextBlockDimBackgroundColor', p.bg2 },
    { 'DVTSourceTextCurrentLineHighlightColor', p.bg4 },
    { 'DVTSourceTextInsertionPointColor', p.accent },
    { 'DVTSourceTextInvisiblesColor', p.indent_active },
    { 'DVTSourceTextSelectionColor', p.sel },
  }
  for _, entry in ipairs(source_entries) do
    xcode_entry(lines, entry[1], xcode_rgba(entry[2]))
  end

  local syntax_roles = {
    { 'xcode.syntax.attribute', p.purple },
    { 'xcode.syntax.character', p.green },
    { 'xcode.syntax.comment', p.comment },
    { 'xcode.syntax.comment.doc', p.comment },
    { 'xcode.syntax.comment.doc.keyword', p.yellow },
    { 'xcode.syntax.declaration.other', p.accent },
    { 'xcode.syntax.declaration.type', p.blue },
    { 'xcode.syntax.identifier.class', p.blue },
    { 'xcode.syntax.identifier.class.system', p.blue },
    { 'xcode.syntax.identifier.constant', p.purple },
    { 'xcode.syntax.identifier.constant.system', p.purple },
    { 'xcode.syntax.identifier.function', p.accent },
    { 'xcode.syntax.identifier.function.system', p.accent },
    { 'xcode.syntax.identifier.macro', p.purple },
    { 'xcode.syntax.identifier.macro.system', p.purple },
    { 'xcode.syntax.identifier.type', p.blue },
    { 'xcode.syntax.identifier.type.system', p.blue },
    { 'xcode.syntax.identifier.variable', p.fg0 },
    { 'xcode.syntax.identifier.variable.system', p.purple },
    { 'xcode.syntax.keyword', p.accent2 },
    { 'xcode.syntax.mark', p.yellow },
    { 'xcode.syntax.markup.aside.kind', p.yellow },
    { 'xcode.syntax.markup.code', p.green },
    { 'xcode.syntax.number', p.orange },
    { 'xcode.syntax.plain', p.fg0 },
    { 'xcode.syntax.preprocessor', p.purple },
    { 'xcode.syntax.string', p.green },
    { 'xcode.syntax.url', p.blue },
  }

  if profile then
    local r = profile.syntax
    local profile_colors = {
      ['xcode.syntax.attribute'] = r.attribute.fg,
      ['xcode.syntax.character'] = r.literal.fg,
      ['xcode.syntax.declaration.other'] = r.definition.fg,
      ['xcode.syntax.declaration.type'] = r.definition.fg,
      ['xcode.syntax.identifier.class'] = r.type.fg,
      ['xcode.syntax.identifier.class.system'] = r.builtin.fg,
      ['xcode.syntax.identifier.constant'] = r.literal.fg,
      ['xcode.syntax.identifier.constant.system'] = r.literal.fg,
      ['xcode.syntax.identifier.function'] = r.call.fg,
      ['xcode.syntax.identifier.function.system'] = r.builtin.fg,
      ['xcode.syntax.identifier.macro'] = r.control.fg,
      ['xcode.syntax.identifier.macro.system'] = r.control.fg,
      ['xcode.syntax.identifier.type'] = r.type.fg,
      ['xcode.syntax.identifier.type.system'] = r.builtin.fg,
      ['xcode.syntax.identifier.variable.system'] = r.builtin.fg,
      ['xcode.syntax.keyword'] = r.control.fg,
      ['xcode.syntax.markup.code'] = r.literal.fg,
      ['xcode.syntax.number'] = (r.number or r.literal).fg,
      ['xcode.syntax.preprocessor'] = r.control.fg,
      ['xcode.syntax.string'] = r.literal.fg,
      ['xcode.syntax.url'] = r.link.fg,
    }
    for _, role in ipairs(syntax_roles) do
      role[2] = profile_colors[role[1]] or role[2]
    end
  end

  lines[#lines + 1] = '    <key>DVTSourceTextSyntaxColors</key>'
  lines[#lines + 1] = '    <dict>'
  for _, role in ipairs(syntax_roles) do
    xcode_entry(lines, role[1], xcode_rgba(role[2]), '      ')
  end
  lines[#lines + 1] = '    </dict>'

  local regular_font = variant == 'dark' and 'SFMono-Medium - 12.0' or 'SFMono-Regular - 12.0'
  lines[#lines + 1] = '    <key>DVTSourceTextSyntaxFonts</key>'
  lines[#lines + 1] = '    <dict>'
  for _, role in ipairs(syntax_roles) do
    xcode_entry(lines, role[1], xcode_font(role[1], regular_font), '      ')
  end
  lines[#lines + 1] = '    </dict>'
  lines[#lines + 1] = '  </dict>'
  lines[#lines + 1] = '</plist>'
  lines[#lines + 1] = ''

  return {
    path = 'contrib/xcode/' .. appearance.slug .. '-' .. variant .. '.xccolortheme',
    content = table.concat(lines, '\n'),
  }
end

-- ---------------------------------------------------------------------------
-- Windows Terminal (settings fragment)
-- ---------------------------------------------------------------------------

local function windows_terminal_scheme(p, name, term)
  local ansi_names = {
    'black',
    'red',
    'green',
    'yellow',
    'blue',
    'purple',
    'cyan',
    'white',
    'brightBlack',
    'brightRed',
    'brightGreen',
    'brightYellow',
    'brightBlue',
    'brightPurple',
    'brightCyan',
    'brightWhite',
  }
  local entries = {
    { 'name', name },
    { 'background', p.bg3 },
    { 'foreground', p.fg0 },
    { 'cursorColor', p.accent },
    { 'selectionBackground', p.sel },
  }
  for i, color_name in ipairs(ansi_names) do
    entries[#entries + 1] = { color_name, term[i - 1] }
  end
  return json_object(entries)
end

local function gen_windows_terminal(dark, light, dark_term, light_term, appearance)
  local content = table.concat({
    json_encode(json_object({
      {
        'schemes',
        {
          windows_terminal_scheme(dark, variant_name(appearance, 'dark'), dark_term),
          windows_terminal_scheme(light, variant_name(appearance, 'light'), light_term),
        },
      },
    })),
    '',
  }, '\n')

  return { path = 'contrib/windows-terminal/' .. appearance.slug .. '.json', content = content }
end

-- ---------------------------------------------------------------------------
-- VS Code (local color theme extension)
-- ---------------------------------------------------------------------------

local function vscode_token_colors(p, appearance, variant)
  local rules = {}
  for _, rule in ipairs(apply_textmate_typography(textmate_scope_rules(p, appearance, variant))) do
    local settings = {}
    if rule[3] then
      settings[#settings + 1] = { 'foreground', rule[3] }
    end
    if rule[4] then
      settings[#settings + 1] = { 'fontStyle', rule[4] }
    end
    rules[#rules + 1] = json_object({
      { 'name', rule[1] },
      { 'scope', rule[2] },
      { 'settings', json_object(settings) },
    })
  end
  return rules
end

local function vscode_terminal_colors(term)
  local names = {
    'terminal.ansiBlack',
    'terminal.ansiRed',
    'terminal.ansiGreen',
    'terminal.ansiYellow',
    'terminal.ansiBlue',
    'terminal.ansiMagenta',
    'terminal.ansiCyan',
    'terminal.ansiWhite',
    'terminal.ansiBrightBlack',
    'terminal.ansiBrightRed',
    'terminal.ansiBrightGreen',
    'terminal.ansiBrightYellow',
    'terminal.ansiBrightBlue',
    'terminal.ansiBrightMagenta',
    'terminal.ansiBrightCyan',
    'terminal.ansiBrightWhite',
  }
  local colors = {}
  for i, name in ipairs(names) do
    colors[#colors + 1] = { name, term[i - 1] }
  end
  return colors
end

local function decorated_semantic_color(name, value)
  local role = typography.role('vscode', name)
  if not role then
    return value
  end
  local entries = {}
  if type(value) == 'string' then
    entries[#entries + 1] = { 'foreground', value }
  else
    for _, entry in ipairs(value.__json_object) do
      entries[#entries + 1] = { entry[1], entry[2] }
    end
  end
  local positions = {}
  for index, entry in ipairs(entries) do
    positions[entry[1]] = index
  end
  local attributes = typography.attributes(role)
  for _, attribute in ipairs({ 'bold', 'italic', 'underline' }) do
    local enabled = attributes[attribute]
    if enabled ~= nil then
      if positions[attribute] then
        entries[positions[attribute]][2] = enabled
      else
        entries[#entries + 1] = { attribute, enabled }
      end
    end
  end
  return json_object(entries)
end

local function gen_vscode_theme(p, variant, term, appearance)
  local is_dark = variant == 'dark'
  local colors = {
    { 'focusBorder', p.accent },
    { 'foreground', p.fg0 },
    { 'descriptionForeground', p.fg2 },
    { 'errorForeground', p.red },
    { 'textLink.foreground', p.blue },
    { 'textLink.activeForeground', p.accent },
    { 'selection.background', p.sel },
    { 'icon.foreground', p.fg1 },
    { 'sash.hoverBorder', p.accent },
    { 'editor.background', p.bg3 },
    { 'editor.foreground', p.fg0 },
    { 'editorLineNumber.foreground', p.line_nr },
    { 'editorLineNumber.activeForeground', p.fg2 },
    { 'editorCursor.foreground', p.accent },
    { 'editor.selectionBackground', p.sel },
    { 'editor.inactiveSelectionBackground', p.bg4 },
    { 'editor.lineHighlightBackground', p.bg5 .. '40' },
    { 'editor.findMatchBackground', p.match_current },
    { 'editor.findMatchHighlightBackground', p.match .. '80' },
    { 'editorWhitespace.foreground', p.fg3 .. '80' },
    { 'editorIndentGuide.background1', p.fg3 .. '40' },
    { 'editorIndentGuide.activeBackground1', p.fg2 .. '80' },
    { 'editorBracketMatch.background', p.bg5 },
    { 'editorBracketMatch.border', p.accent },
    { 'editorBracketHighlight.foreground1', p.yellow },
    { 'editorBracketHighlight.foreground2', p.blue },
    { 'editorBracketHighlight.foreground3', p.accent2 },
    { 'editorGutter.addedBackground', p.green },
    { 'editorGutter.modifiedBackground', p.yellow },
    { 'editorGutter.deletedBackground', p.red },
    { 'diffEditor.insertedTextBackground', p.diff_add },
    { 'diffEditor.removedTextBackground', p.diff_del },
    { 'editorError.foreground', p.red },
    { 'editorWarning.foreground', p.yellow },
    { 'editorInfo.foreground', p.blue },
    { 'editorHint.foreground', p.cyan },
    { 'activityBar.background', p.bg2 },
    { 'activityBar.foreground', p.fg0 },
    { 'activityBar.inactiveForeground', p.fg2 },
    { 'activityBarBadge.background', p.accent },
    { 'activityBarBadge.foreground', p.bg3 },
    { 'sideBar.background', p.bg2 },
    { 'sideBar.foreground', p.fg1 },
    { 'sideBarTitle.foreground', p.fg0 },
    { 'sideBarSectionHeader.background', p.bg3 },
    { 'list.activeSelectionBackground', p.sel },
    { 'list.activeSelectionForeground', p.fg0 },
    { 'list.inactiveSelectionBackground', p.bg4 },
    { 'list.hoverBackground', p.bg4 },
    { 'list.focusBackground', p.bg4 },
    { 'input.background', p.bg4 },
    { 'input.placeholderForeground', p.fg2 },
    { 'editor.placeholder.foreground', p.fg2 },
    { 'dropdown.background', p.bg4 },
    { 'quickInput.background', p.bg2 },
    { 'quickInput.foreground', p.fg0 },
    { 'quickInputList.focusBackground', p.sel },
    { 'panel.background', p.bg2 },
    { 'panel.border', p.bg5 },
    { 'panelTitle.activeForeground', p.fg0 },
    { 'panelTitle.inactiveForeground', p.fg2 },
    { 'statusBar.background', p.bg2 },
    { 'statusBar.foreground', p.fg1 },
    { 'statusBar.noFolderBackground', p.bg2 },
    { 'statusBar.debuggingBackground', p.purple },
    { 'statusBar.debuggingForeground', p.bg3 },
    { 'statusBarItem.prominentBackground', p.sel },
    { 'statusBarItem.prominentForeground', p.fg0 },
    { 'titleBar.activeBackground', p.bg2 },
    { 'titleBar.activeForeground', p.fg0 },
    { 'titleBar.inactiveBackground', p.bg1 },
    { 'titleBar.inactiveForeground', p.fg2 },
    { 'tab.activeBackground', p.bg3 },
    { 'tab.activeForeground', p.fg0 },
    { 'tab.inactiveBackground', p.bg2 },
    { 'tab.inactiveForeground', p.fg2 },
    { 'tab.border', p.bg2 },
    { 'terminal.background', p.bg3 },
    { 'terminal.foreground', p.fg0 },
    { 'terminalCursor.foreground', p.accent },
    { 'terminal.selectionBackground', p.sel },
    { 'peekViewResult.selectionBackground', p.sel },
    { 'peekViewResult.selectionForeground', p.fg0 },
    { 'symbolIcon.classForeground', p.yellow },
    { 'symbolIcon.enumeratorForeground', p.yellow },
    { 'symbolIcon.eventForeground', p.yellow },
    { 'testing.iconPassed', p.green },
    { 'gitDecoration.addedResourceForeground', p.green },
    { 'gitDecoration.modifiedResourceForeground', p.yellow },
    { 'gitDecoration.deletedResourceForeground', p.red },
    { 'gitDecoration.renamedResourceForeground', p.purple },
    { 'gitDecoration.untrackedResourceForeground', p.green },
    { 'gitDecoration.ignoredResourceForeground', p.fg3 },
    { 'gitDecoration.stageModifiedResourceForeground', p.yellow },
    { 'gitDecoration.stageDeletedResourceForeground', p.red },
    { 'gitDecoration.conflictingResourceForeground', p.accent },
    { 'mergeEditor.conflictingLines.background', p.yellow .. '40' },
    { 'mergeEditor.conflict.unhandledFocused.border', p.yellow },
    { 'mergeEditor.conflict.unhandledUnfocused.border', p.yellow .. '80' },
    { 'mergeEditor.conflict.handledFocused.border', p.fg3 },
    -- These five stay distinct under simulated color blindness in every appearance.
    { 'scmGraph.foreground1', p.yellow },
    { 'scmGraph.foreground2', p.blue },
    { 'scmGraph.foreground3', p.accent2 },
    { 'scmGraph.foreground4', p.fg0 },
    { 'scmGraph.foreground5', p.faded },
    { 'scmGraph.historyItemBaseRefColor', p.accent },
    { 'scmGraph.historyItemHoverAdditionsForeground', p.green },
    { 'scmGraph.historyItemHoverDeletionsForeground', p.red },
  }
  extend_lines(colors, vscode_terminal_colors(term))

  local semantic_colors = {
    { 'class', p.blue },
    { 'enum', p.blue },
    { 'interface', p.blue },
    { 'struct', p.blue },
    { 'type', p.blue },
    { 'typeParameter', p.blue },
    { 'namespace', p.blue },
    { 'function', p.accent },
    { 'method', p.accent },
    { 'macro', p.purple },
    { 'keyword', p.accent2 },
    { 'string', p.green },
    { 'number', p.orange },
    { 'enumMember', p.purple },
    { 'variable.readonly', p.purple },
    { 'property.readonly', p.property },
    { 'parameter', p.fg1 },
    { '*.deprecated', json_object({ { 'strikethrough', true } }) },
    { '*.readonly', json_object({ { 'foreground', p.purple } }) },
    -- Outrank `*.readonly`, as Neovim does. See docs/lsp-semantic-tokens.md.
    { 'parameter.readonly', p.fg1 },
    { 'variable.readonly:lua', p.fg0 },
    { 'variable.readonly:javascript', p.fg0 },
    { 'variable.readonly:javascriptreact', p.fg0 },
    { 'variable.readonly:typescript', p.fg0 },
    { 'variable.readonly:typescriptreact', p.fg0 },
    { '*.async', json_object({ { 'italic', true } }) },
    { '*.static', json_object({ { 'italic', true } }) },
    { '*.abstract', json_object({ { 'italic', true } }) },
  }
  if appearance.roles then
    local profile = role_profile(p, variant, appearance)
    local r = profile.syntax
    local number = r.number or r.literal
    local property = r.property or r.literal

    semantic_colors = {
      { 'class', r.type.fg },
      { 'enum', r.type.fg },
      { 'interface', r.type.fg },
      { 'struct', r.type.fg },
      { 'type', r.type.fg },
      { 'typeParameter', r.type.fg },
      { 'namespace', r.type.fg },
      { 'function', r.call.fg },
      { 'method', r.call.fg },
      { 'macro', r.control.fg },
      { 'keyword', r.control.fg },
      { 'string', r.literal.fg },
      { 'number', number.fg },
      { 'enumMember', r.literal.fg },
      { 'variable.readonly', r.literal.fg },
      { 'property.readonly', property.fg },
      { 'parameter', r.parameter.fg },
      { '*.deprecated', json_object({ { 'strikethrough', true } }) },
      { '*.readonly', json_object({ { 'foreground', r.literal.fg } }) },
      { 'parameter.readonly', r.parameter.fg },
      { 'variable.readonly:lua', r.variable.fg },
      { 'variable.readonly:javascript', r.variable.fg },
      { 'variable.readonly:javascriptreact', r.variable.fg },
      { 'variable.readonly:typescript', r.variable.fg },
      { 'variable.readonly:typescriptreact', r.variable.fg },
      { '*.async', json_object({ { 'italic', true } }) },
      { '*.static', json_object({ { 'italic', true } }) },
      { '*.abstract', json_object({ { 'italic', true } }) },
      { '*.defaultLibrary', r.builtin.fg },
    }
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
      for _, modifier in ipairs({ 'declaration', 'definition' }) do
        semantic_colors[#semantic_colors + 1] = {
          token_type .. '.' .. modifier,
          r.definition.fg,
        }
      end
    end
  end

  local semantic_names = {}
  for _, entry in ipairs(semantic_colors) do
    semantic_names[entry[1]] = true
  end
  for _, name in ipairs({ '*.declaration', '*.definition', '*.modification', '*.defaultLibrary', '*.documentation' }) do
    if not semantic_names[name] then
      semantic_colors[#semantic_colors + 1] = { name, json_object({}) }
    end
  end
  for _, name in ipairs(typography.vscode_exact_selectors()) do
    if not semantic_names[name] then
      semantic_colors[#semantic_colors + 1] = { name, json_object({}) }
    end
  end
  for _, entry in ipairs(semantic_colors) do
    entry[2] = decorated_semantic_color(entry[1], entry[2])
  end

  local theme = json_object({
    { 'name', variant_name(appearance, variant) },
    { 'type', is_dark and 'dark' or 'light' },
    { 'colors', json_object(colors) },
    { 'tokenColors', vscode_token_colors(p, appearance, variant) },
    { 'semanticHighlighting', true },
    {
      'semanticTokenColors',
      json_object(semantic_colors),
    },
  })

  local content = table.concat({ json_encode(theme), '' }, '\n')
  return {
    path = 'contrib/vscode/themes/' .. appearance.slug .. '-' .. variant .. '-color-theme.json',
    content = content,
  }
end

local function gen_vscode_package(appearances)
  local themes = {}
  for _, appearance in ipairs(appearances) do
    for _, variant in ipairs({ 'dark', 'light' }) do
      themes[#themes + 1] = json_object({
        { 'label', variant_name(appearance, variant) },
        { 'uiTheme', variant == 'dark' and 'vs-dark' or 'vs' },
        { 'path', './themes/' .. appearance.slug .. '-' .. variant .. '-color-theme.json' },
      })
    end
  end
  local manifest = json_object({
    { 'name', 'token-vscode-themes' },
    { 'displayName', 'Token VS Code Themes' },
    { 'description', 'Local VS Code themes generated from the Token colorscheme palette.' },
    { 'version', '0.0.0' },
    { 'publisher', 'thorstenrhau' },
    { 'author', json_object({ { 'name', 'Thorsten Rhau' } }) },
    { 'engines', json_object({ { 'vscode', '^1.80.0' } }) },
    {
      'contributes',
      json_object({
        {
          'themes',
          themes,
        },
      }),
    },
  })

  return { path = 'contrib/vscode/package.json', content = table.concat({ json_encode(manifest), '' }, '\n') }
end

-- ---------------------------------------------------------------------------
-- Obsidian (local app theme)
-- ---------------------------------------------------------------------------

local function obsidian_rgb(hex)
  local h = strip(hex)
  return table.concat({
    tonumber(h:sub(1, 2), 16),
    tonumber(h:sub(3, 4), 16),
    tonumber(h:sub(5, 6), 16),
  }, ', ')
end

local function obsidian_number(value)
  local formatted = string.format('%.2f', value)
  return (formatted:gsub('%.?0+$', ''))
end

local function obsidian_hsl(hex)
  local h = strip(hex)
  local r = tonumber(h:sub(1, 2), 16) / 255
  local g = tonumber(h:sub(3, 4), 16) / 255
  local b = tonumber(h:sub(5, 6), 16) / 255
  local max = math.max(r, g, b)
  local min = math.min(r, g, b)
  local lightness = (max + min) / 2
  local hue = 0
  local saturation = 0

  if max ~= min then
    local delta = max - min
    saturation = lightness > 0.5 and delta / (2 - max - min) or delta / (max + min)
    if max == r then
      hue = (g - b) / delta + (g < b and 6 or 0)
    elseif max == g then
      hue = (b - r) / delta + 2
    else
      hue = (r - g) / delta + 4
    end
    hue = hue / 6
  end

  return obsidian_number(hue * 360), obsidian_number(saturation * 100) .. '%', obsidian_number(lightness * 100) .. '%'
end

local function obsidian_theme_block(p, variant, appearance)
  local profile = role_profile(p, variant, appearance)
  local headings = heading_colors(p, profile)
  local code_literal = profile and profile.syntax.literal.fg or p.green
  local code_tag = profile and profile.syntax.tag.fg or p.purple
  local link = profile and profile.syntax.link.fg or p.blue
  -- Appearances whose links use the accent hover in blue, so hover stays visible.
  local link_hover = link == p.accent and p.blue or p.accent
  local base = variant == 'dark'
      and {
        p.bg0,
        p.bg1,
        p.bg2,
        p.bg3,
        p.bg4,
        p.bg5,
        p.fg3,
        p.fg3,
        p.fg2,
        p.fg2,
        p.fg1,
        p.fg0,
      }
    or {
      p.bg3,
      p.bg2,
      p.bg4,
      p.bg1,
      p.bg5,
      p.bg0,
      p.line_nr,
      p.indent_active,
      p.fg3,
      p.fg2,
      p.fg1,
      p.fg0,
    }
  local base_names = { '00', '05', '10', '20', '25', '30', '35', '40', '50', '60', '70', '100' }
  local lines = { '.theme-' .. variant .. ' {' }
  local accent_h, accent_s, accent_l = obsidian_hsl(p.accent)

  for i, name in ipairs(base_names) do
    lines[#lines + 1] = '  --color-base-' .. name .. ': ' .. base[i] .. ';'
  end

  local colors = {
    { 'red', p.red },
    { 'orange', p.accent2 },
    { 'yellow', p.yellow },
    { 'green', p.green },
    { 'cyan', p.cyan },
    { 'blue', p.blue },
    { 'purple', p.purple },
    { 'pink', p.purple },
  }
  for _, color in ipairs(colors) do
    lines[#lines + 1] = '  --color-' .. color[1] .. ': ' .. color[2] .. ';'
    lines[#lines + 1] = '  --color-' .. color[1] .. '-rgb: ' .. obsidian_rgb(color[2]) .. ';'
  end

  extend_lines(lines, {
    '',
    '  --accent-h: ' .. accent_h .. ';',
    '  --accent-s: ' .. accent_s .. ';',
    '  --accent-l: ' .. accent_l .. ';',
    '',
    '  --background-primary: ' .. p.bg3 .. ';',
    '  --background-primary-alt: ' .. p.bg2 .. ';',
    '  --background-secondary: ' .. p.bg2 .. ';',
    '  --background-secondary-alt: ' .. p.bg1 .. ';',
    '  --background-modifier-hover: ' .. p.bg4 .. ';',
    '  --background-modifier-active-hover: ' .. p.bg5 .. ';',
    '  --background-modifier-border: ' .. p.bg5 .. ';',
    '  --background-modifier-border-hover: ' .. p.fg3 .. ';',
    '  --background-modifier-border-focus: var(--interactive-accent);',
    '  --background-modifier-form-field: ' .. p.bg2 .. ';',
    '',
    '  --interactive-normal: ' .. p.bg4 .. ';',
    '  --interactive-hover: ' .. p.bg5 .. ';',
    '',
    '  --text-normal: ' .. p.fg0 .. ';',
    '  --text-muted: ' .. p.fg2 .. ';',
    '  --text-faint: ' .. p.fg3 .. ';',
    '  --text-on-accent: ' .. p.bg3 .. ';',
    '  --text-on-accent-inverted: ' .. p.bg3 .. ';',
    '  --text-success: ' .. p.green .. ';',
    '  --text-warning: ' .. p.yellow .. ';',
    '  --text-error: ' .. p.red .. ';',
    '  --text-selection: ' .. p.sel .. ';',
    '  --text-highlight-bg: ' .. p.match .. ';',
    '  --caret-color: ' .. p.accent .. ';',
    '',
    '  --link-color: ' .. link .. ';',
    '  --link-color-hover: ' .. link_hover .. ';',
    '  --link-external-color: ' .. link .. ';',
    '  --link-external-color-hover: ' .. link_hover .. ';',
    '  --tag-color: ' .. p.accent2 .. ';',
    '  --tag-color-hover: ' .. p.accent .. ';',
    '  --tag-background: ' .. p.bg4 .. ';',
    '  --tag-background-hover: ' .. p.bg5 .. ';',
    '',
    '  --h1-color: ' .. headings[1] .. ';',
    '  --h2-color: ' .. headings[2] .. ';',
    '  --h3-color: ' .. headings[3] .. ';',
    '  --h4-color: ' .. headings[4] .. ';',
    '  --h5-color: ' .. headings[5] .. ';',
    '  --h6-color: ' .. headings[6] .. ';',
    '',
    '  --code-normal: ' .. p.fg0 .. ';',
    '  --code-background: ' .. p.bg1 .. ';',
    '  --code-comment: ' .. p.comment .. ';',
    '  --code-function: ' .. (profile and profile.syntax.call.fg or p.accent) .. ';',
    '  --code-important: ' .. p.red .. ';',
    '  --code-keyword: ' .. (profile and profile.syntax.control.fg or p.accent2) .. ';',
    '  --code-operator: ' .. (profile and profile.syntax.operator.fg or p.fg1) .. ';',
    '  --code-property: ' .. (profile and (profile.syntax.property or profile.syntax.variable).fg or p.property) .. ';',
    '  --code-punctuation: ' .. p.comment .. ';',
    '  --code-string: ' .. code_literal .. ';',
    '  --code-tag: ' .. code_tag .. ';',
    '  --code-value: ' .. (profile and (profile.syntax.number or profile.syntax.literal).fg or p.orange) .. ';',
    '}',
  })

  return (table.concat(lines, '\n'):gsub('#%x%x%x%x%x%x', string.lower))
end

local OBSIDIAN_TYPOGRAPHY_SELECTORS = {
  '.cm-comment',
  '.token.comment',
  '.cm-keyword',
  '.token.keyword',
  '.cm-def:not(.cm-hmd-frontmatter)',
}

local function obsidian_typography_lines()
  local lines = {}
  for _, selector in ipairs(OBSIDIAN_TYPOGRAPHY_SELECTORS) do
    local attributes = typography.attributes(typography.role('obsidian', selector))
    local declaration = attributes.bold and 'font-weight: bold;' or 'font-style: italic;'
    lines[#lines + 1] = selector .. ' { ' .. declaration .. ' }'
  end
  return table.concat(lines, '\n')
end

local function gen_obsidian_theme(dark, light, appearance)
  local content = table.concat({
    '/* Generated by token colorscheme. Do not edit manually. */',
    '',
    obsidian_theme_block(dark, 'dark', appearance),
    '',
    obsidian_theme_block(light, 'light', appearance),
    '',
    obsidian_typography_lines(),
    '',
  }, '\n')

  local prefix = appearance.obsidian_dir or 'contrib/obsidian/' .. appearance.slug .. '/'
  return { path = prefix .. 'theme.css', content = content }
end

local function gen_obsidian_manifest(appearance)
  local manifest = json_object({
    { 'name', appearance.display_name },
    { 'version', '1.0.0' },
    { 'minAppVersion', '1.0.0' },
    { 'author', 'Thorsten Rhau' },
    { 'authorUrl', 'https://github.com/ThorstenRhau' },
  })

  local prefix = appearance.obsidian_dir or 'contrib/obsidian/' .. appearance.slug .. '/'
  return { path = prefix .. 'manifest.json', content = table.concat({ json_encode(manifest), '' }, '\n') }
end

-- ---------------------------------------------------------------------------
-- lazygit (YAML)
-- ---------------------------------------------------------------------------

local function gen_lazygit(p, variant, _term, appearance)
  local content = table.concat({
    '# yaml-language-server: $schema=https://raw.githubusercontent.com/jesseduffield/lazygit/master/schema/config.json',
    '# Generated by token colorscheme. Do not edit manually.',
    '# Merge this into your lazygit config.yml.',
    '',
    'gui:',
    '  theme:',
    '    activeBorderColor:',
    '      - "' .. p.accent .. '"',
    '      - bold',
    '    inactiveBorderColor:',
    '      - "' .. p.fg3 .. '"',
    '    searchingActiveBorderColor:',
    '      - "' .. p.yellow .. '"',
    '      - bold',
    '    optionsTextColor:',
    '      - "' .. p.blue .. '"',
    '    selectedLineBgColor:',
    '      - "' .. p.sel .. '"',
    '    inactiveViewSelectedLineBgColor:',
    '      - "' .. p.bg4 .. '"',
    '    cherryPickedCommitFgColor:',
    '      - "' .. p.blue .. '"',
    '    cherryPickedCommitBgColor:',
    '      - "' .. p.bg4 .. '"',
    '    markedBaseCommitFgColor:',
    '      - "' .. p.purple .. '"',
    '    markedBaseCommitBgColor:',
    '      - "' .. p.bg4 .. '"',
    '    unstagedChangesColor:',
    '      - "' .. p.red .. '"',
    '    defaultFgColor:',
    '      - "' .. p.fg0 .. '"',
    '',
  }, '\n')

  return { path = 'contrib/lazygit/' .. appearance.slug .. '-' .. variant .. '.yml', content = content }
end

-- ---------------------------------------------------------------------------
-- ripgrep (.ripgreprc)
-- ---------------------------------------------------------------------------

local function gen_ripgrep(p, variant, _term, appearance)
  -- Paths follow the `path` role, as `@string.special.path` does in Neovim.
  local profile = role_profile(p, variant, appearance)
  local path = profile and profile.syntax.path or { fg = p.blue }
  local content = table.concat({
    '# Generated by token colorscheme. Do not edit manually.',
    '--colors=match:none',
    '--colors=match:fg:' .. rgb_fmt(p.accent),
    '--colors=match:style:bold',
    '--colors=path:none',
    '--colors=path:fg:' .. rgb_fmt(path.fg),
    '--colors=path:style:nobold',
    '--colors=line:none',
    '--colors=line:fg:' .. rgb_fmt(p.fg2),
    '--colors=line:style:nobold',
    '--colors=column:none',
    '--colors=column:fg:' .. rgb_fmt(p.fg3),
    '--colors=column:style:nobold',
    '',
  }, '\n')

  return { path = 'contrib/ripgrep/' .. appearance.slug .. '-' .. variant .. '.ripgreprc', content = content }
end

-- ---------------------------------------------------------------------------
-- starship (TOML palette)
-- ---------------------------------------------------------------------------

local function gen_starship(p, variant, _term, appearance)
  local content = table.concat({
    '# Generated by token colorscheme. Do not edit manually.',
    '# Add palette = "' .. appearance.slug .. '-' .. variant .. '" to your starship.toml to use these colors.',
    '',
    '[palettes.' .. appearance.slug .. '-' .. variant .. ']',
    'bg      = "' .. p.bg3 .. '"',
    'fg      = "' .. p.fg0 .. '"',
    'muted   = "' .. p.fg2 .. '"',
    'subtle  = "' .. p.fg3 .. '"',
    'accent  = "' .. p.accent .. '"',
    'accent2 = "' .. p.accent2 .. '"',
    'blue    = "' .. p.blue .. '"',
    'green   = "' .. p.green .. '"',
    'red     = "' .. p.red .. '"',
    'yellow  = "' .. p.yellow .. '"',
    'purple  = "' .. p.purple .. '"',
    'cyan    = "' .. p.cyan .. '"',
    'orange  = "' .. p.accent2 .. '"',
    '',
  }, '\n')

  return { path = 'contrib/starship/' .. appearance.slug .. '-' .. variant .. '.toml', content = content }
end

-- ---------------------------------------------------------------------------
-- tmux (.conf)
-- ---------------------------------------------------------------------------

local function gen_tmux(p, variant, _term, appearance)
  local status_bg = variant == 'light' and p.bg4 or p.bg0
  local content = table.concat({
    '# Generated by token colorscheme. Do not edit manually.',
    '# Source this file from your tmux.conf: source-file /path/to/' .. appearance.slug .. '-' .. variant .. '.conf',
    '',
    '# Status bar',
    'set -g status-style "bg=' .. status_bg .. ',fg=' .. p.fg1 .. '"',
    'set -g status-left-style "bg=' .. status_bg .. ',fg=' .. p.accent .. ',bold"',
    'set -g status-right-style "bg=' .. status_bg .. ',fg=' .. p.fg2 .. '"',
    '',
    '# Window status',
    'setw -g window-status-style "bg=' .. status_bg .. ',fg=' .. p.fg2 .. '"',
    'setw -g window-status-current-style "bg=' .. status_bg .. ',fg=' .. p.blue .. ',bold"',
    'setw -g window-status-activity-style "bg=' .. status_bg .. ',fg=' .. p.yellow .. '"',
    'setw -g window-status-bell-style "bg=' .. status_bg .. ',fg=' .. p.red .. '"',
    '',
    '# Pane borders',
    'set -g pane-border-style "fg=' .. p.fg3 .. '"',
    'set -g pane-active-border-style "fg=' .. p.blue .. '"',
    '',
    '# Messages',
    'set -g message-style "bg=' .. p.bg3 .. ',fg=' .. p.fg0 .. '"',
    'set -g message-command-style "bg=' .. p.bg3 .. ',fg=' .. p.fg0 .. '"',
    '',
    '# Copy mode',
    'setw -g mode-style "bg=' .. p.sel .. ',fg=' .. p.fg0 .. '"',
    '',
    '# Clock',
    'setw -g clock-mode-colour "' .. p.accent .. '"',
    '',
    '# Display panes',
    'set -g display-panes-active-colour "' .. p.accent .. '"',
    'set -g display-panes-colour "' .. p.fg3 .. '"',
    '',
  }, '\n')

  return { path = 'contrib/tmux/' .. appearance.slug .. '-' .. variant .. '.conf', content = content }
end

-- ---------------------------------------------------------------------------
-- tuicr (local theme TOML plus its syntax .tmTheme)
-- ---------------------------------------------------------------------------

local function gen_tuicr(p, variant, appearance)
  local name = appearance.slug .. '-' .. variant
  local add_bg, del_bg = diff_line_bg(p, variant)
  local colors = {
    { 'panel_bg', p.bg3 },
    { 'bg_highlight', p.sel },
    { 'fg_primary', p.fg0 },
    { 'fg_secondary', p.fg1 },
    { 'fg_dim', p.fg3 },
    { 'diff_add', p.green },
    { 'diff_add_bg', add_bg },
    { 'diff_del', p.red },
    { 'diff_del_bg', del_bg },
    { 'diff_context', p.fg0 },
    { 'diff_hunk_header', p.blue },
    { 'expanded_context_fg', p.fg3 },
    { 'syntax_add_bg', add_bg },
    { 'syntax_del_bg', del_bg },
    { 'file_added', p.green },
    { 'file_modified', p.yellow },
    { 'file_deleted', p.red },
    { 'file_renamed', p.purple },
    { 'reviewed', p.green },
    { 'pending', p.yellow },
    { 'comment_note', p.blue },
    { 'comment_suggestion', p.cyan },
    { 'comment_issue', p.red },
    { 'comment_praise', p.green },
    { 'border_focused', p.accent },
    { 'border_unfocused', p.fg3 },
    { 'status_bar_bg', p.bg1 },
    { 'cursor_color', p.accent },
    { 'cursor_line_bg', p.bg4 },
    { 'branch_name', p.purple },
    { 'help_indicator', p.fg3 },
    { 'message_info_fg', p.bg3 },
    { 'message_info_bg', p.blue },
    { 'message_warning_fg', p.bg3 },
    { 'message_warning_bg', p.yellow },
    { 'message_error_fg', p.bg3 },
    { 'message_error_bg', p.red },
    { 'update_badge_fg', p.bg3 },
    { 'update_badge_bg', p.yellow },
    { 'mode_fg', p.bg3 },
    { 'mode_bg', p.accent },
  }

  local lines = {
    '# Generated by token colorscheme. Do not edit manually.',
    '# Copy this file and ' .. name .. '.tmTheme to the tuicr themes directory.',
    '',
    'syntax_theme = "' .. name .. '.tmTheme"',
    '',
  }
  for _, color in ipairs(colors) do
    lines[#lines + 1] = color[1] .. ' = "' .. color[2] .. '"'
  end
  lines[#lines + 1] = ''

  return {
    { path = 'contrib/tuicr/' .. name .. '.toml', content = table.concat(lines, '\n') },
    { path = 'contrib/tuicr/' .. name .. '.tmTheme', content = tmtheme_content(p, variant, appearance) },
  }
end

-- ---------------------------------------------------------------------------
-- zsh (sourceable .zsh)
-- ---------------------------------------------------------------------------

local function gen_zsh(p, variant, _term, appearance)
  local s = strip
  local F = 'FAST_HIGHLIGHT_STYLES'
  local zle_selected = 'fg=#' .. s(p.fg0) .. ',bg=#' .. s(p.sel)
  local profile = role_profile(p, variant, appearance)
  local r = profile and profile.syntax
  local keyword = s(r and r.control.fg or p.accent2)
  local command = s(r and r.call.fg or p.blue)
  local func = s(r and r.call.fg or p.accent)
  local builtin = s(r and r.builtin.fg or p.blue)
  local literal = s(r and r.literal.fg or p.green)
  local number = s(r and (r.number or r.literal).fg or p.orange)
  local variable = s(r and r.variable.fg or p.purple)
  local lines = {
    '# Generated by token colorscheme. Do not edit manually.',
    '# Source this file from your .zshrc to apply ' .. appearance.slug .. ' ' .. variant .. ' colors.',
    '',
    '# ZLE selection and pasted text',
    'zle_highlight=(${zle_highlight:#region:*})',
    'zle_highlight=(${zle_highlight:#paste:*} "region:' .. zle_selected .. '" "paste:' .. zle_selected .. '")',
    '',
    '# fast-syntax-highlighting',
    'typeset -gA ' .. F,
    F .. "[default]='none'",
    F .. "[unknown-token]='fg=#" .. s(p.red) .. "'",
    F .. "[reserved-word]='fg=#" .. keyword .. ",bold'",
    F .. "[alias]='fg=#" .. command .. "'",
    F .. "[suffix-alias]='fg=#" .. command .. "'",
    F .. "[global-alias]='fg=#" .. command .. "'",
    F .. "[builtin]='fg=#" .. builtin .. "'",
    F .. "[function]='fg=#" .. func .. "'",
    F .. "[command]='fg=#" .. command .. "'",
    F .. "[precommand]='fg=#" .. keyword .. "'",
    F .. "[subcommand]='fg=#" .. keyword .. "'",
    F .. "[commandseparator]='fg=#" .. s(p.comment) .. "'",
    F .. "[hashed-command]='fg=#" .. command .. "'",
    F .. "[autodirectory]='fg=#" .. s(p.fg1) .. ",underline'",
    F .. "[path]='fg=#" .. s(p.fg1) .. ",underline'",
    F .. "[path_pathseparator]='fg=#" .. s(p.fg2) .. ",underline'",
    F .. "[path_prefix]='fg=#" .. s(p.fg1) .. ",underline'",
    F .. "[path-to-dir]='fg=#" .. s(p.fg1) .. ",underline'",
    F .. "[globbing]='fg=#" .. s(p.purple) .. "'",
    F .. "[globbing-ext]='fg=#" .. s(p.purple) .. "'",
    F .. "[history-expansion]='fg=#" .. s(p.purple) .. "'",
    F .. "[back-quoted-argument]='fg=#" .. s(p.fg2) .. "'",
    F .. "[single-quoted-argument]='fg=#" .. literal .. "'",
    F .. "[double-quoted-argument]='fg=#" .. literal .. "'",
    F .. "[dollar-quoted-argument]='fg=#" .. literal .. "'",
    F .. "[single-quoted-argument-unclosed]='fg=#" .. s(p.red) .. ",underline'",
    F .. "[double-quoted-argument-unclosed]='fg=#" .. s(p.red) .. ",underline'",
    F .. "[dollar-quoted-argument-unclosed]='fg=#" .. s(p.red) .. ",underline'",
    F .. "[back-or-dollar-double-quoted-argument]='fg=#" .. s(p.purple) .. "'",
    F .. "[back-dollar-quoted-argument]='fg=#" .. s(p.purple) .. "'",
    F .. "[assign]='fg=#" .. s(p.fg0) .. "'",
    F .. "[assign-array-bracket]='fg=#" .. literal .. "'",
    F .. "[redirection]='fg=#" .. s(r and r.operator.fg or p.purple) .. "'",
    F .. "[comment]='fg=#" .. s(p.comment) .. ",italic'",
    F .. "[single-hyphen-option]='fg=#" .. s(p.fg1) .. "'",
    F .. "[double-hyphen-option]='fg=#" .. s(p.fg1) .. "'",
    F .. "[variable]='fg=#" .. variable .. "'",
    F .. "[for-loop-variable]='fg=#" .. s(p.fg0) .. "'",
    F .. "[for-loop-operator]='fg=#" .. keyword .. "'",
    F .. "[for-loop-number]='fg=#" .. number .. "'",
    F .. "[for-loop-separator]='fg=#" .. s(p.comment) .. "'",
    F .. "[exec-descriptor]='fg=#" .. keyword .. "'",
    F .. "[here-string-tri]='fg=#" .. keyword .. "'",
    F .. "[here-string-text]='none'",
    F .. "[here-string-var]='fg=#" .. variable .. "'",
    F .. "[mathvar]='fg=#" .. s(p.blue) .. "'",
    F .. "[mathnum]='fg=#" .. number .. "'",
    F .. "[matherr]='fg=#" .. s(p.red) .. "'",
    F .. "[case-input]='fg=#" .. literal .. "'",
    F .. "[case-parentheses]='fg=#" .. keyword .. "'",
    F .. "[case-condition]='fg=#" .. s(p.blue) .. "'",
    F .. "[paired-bracket]='fg=#" .. s(p.blue) .. "'",
    F .. "[bracket-level-1]='fg=#" .. s(p.green) .. "'",
    F .. "[bracket-level-2]='fg=#" .. s(p.accent2) .. "'",
    F .. "[bracket-level-3]='fg=#" .. s(p.cyan) .. "'",
    F .. "[single-sq-bracket]='fg=#" .. s(p.blue) .. "'",
    F .. "[double-sq-bracket]='fg=#" .. s(p.blue) .. "'",
    F .. "[double-paren]='fg=#" .. keyword .. "'",
    F .. "[optarg-string]='fg=#" .. literal .. "'",
    F .. "[optarg-number]='fg=#" .. number .. "'",
    F .. "[recursive-base]='none'",
    F .. "[correct-subtle]='fg=#" .. s(p.blue) .. "'",
    F .. "[incorrect-subtle]='fg=#" .. s(p.red) .. "'",
    F .. "[subtle-separator]='fg=#" .. s(p.green) .. "'",
    F .. "[subtle-bg]='bg=#" .. s(p.match) .. "'",
    '',
    '# zsh-autosuggestions',
    "ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=#" .. s(p.line_nr) .. "'",
    '',
    '# LS_COLORS (GNU ls, tree, zsh completion)',
    "export LS_COLORS='"
      .. 'di=1;'
      .. sgr_rgb(p.blue)
      .. ':'
      .. 'ln='
      .. sgr_rgb(p.purple)
      .. ':'
      .. 'or='
      .. sgr_rgb(p.red)
      .. ':'
      .. 'mi=9;'
      .. sgr_rgb(p.red)
      .. ':'
      .. 'so='
      .. sgr_rgb(p.green)
      .. ':'
      .. 'pi='
      .. sgr_rgb(p.yellow)
      .. ':'
      .. 'ex='
      .. sgr_rgb(p.accent)
      .. ':'
      .. 'bd='
      .. sgr_rgb(p.cyan)
      .. ':'
      .. 'cd='
      .. sgr_rgb(p.cyan)
      .. ':'
      .. 'su=1;'
      .. sgr_rgb(p.red)
      .. ':'
      .. 'sg=1;'
      .. sgr_rgb(p.yellow)
      .. ':'
      .. 'tw=1;'
      .. sgr_rgb(p.green)
      .. ':'
      .. 'ow=4;'
      .. sgr_rgb(p.blue)
      .. ':'
      .. 'st=1;'
      .. sgr_rgb(p.blue)
      .. "'",
    '',
    '# LSCOLORS (BSD ls)',
    'export CLICOLOR=1',
    "export LSCOLORS='ExfxcxdxBxgxgxBxDxCxex'",
    '',
    '# Completion',
    'zstyle \':completion:*\' list-colors "${(s.:.)LS_COLORS}" ' .. '"ma=' .. sgr_bg_rgb(p.sel) .. ';' .. sgr_rgb(
      p.fg0
    ) .. '"',
    "zstyle ':completion:*:descriptions' format '%F{#" .. s(p.fg2) .. "}-- %d --%f'",
    "zstyle ':completion:*:messages' format '%F{#" .. s(p.fg2) .. "}-- %d --%f'",
    "zstyle ':completion:*:warnings' format '%F{#" .. s(p.red) .. "}-- no matches --%f'",
    '',
    '# fzf-tab',
    fzf_tab_flags(p),
    "zstyle ':fzf-tab:*' default-color $'\\033[" .. sgr_rgb(p.fg0) .. "m'",
    "zstyle ':fzf-tab:*' group-colors " .. table.concat({
      "$'\\033[" .. sgr_rgb(p.blue) .. "m'",
      "$'\\033[" .. sgr_rgb(p.green) .. "m'",
      "$'\\033[" .. sgr_rgb(p.accent2) .. "m'",
      "$'\\033[" .. sgr_rgb(p.purple) .. "m'",
      "$'\\033[" .. sgr_rgb(p.cyan) .. "m'",
      "$'\\033[" .. sgr_rgb(p.accent) .. "m'",
      "$'\\033[" .. sgr_rgb(p.yellow) .. "m'",
      "$'\\033[" .. sgr_rgb(p.red) .. "m'",
    }, ' '),
    '',
    '# Prompt helpers',
    "export TOKEN_FG='" .. p.fg0 .. "'",
    "export TOKEN_BG='" .. p.bg3 .. "'",
    "export TOKEN_ACCENT='" .. p.accent .. "'",
    "export TOKEN_ACCENT2='" .. p.accent2 .. "'",
    "export TOKEN_BLUE='" .. p.blue .. "'",
    "export TOKEN_GREEN='" .. p.green .. "'",
    "export TOKEN_RED='" .. p.red .. "'",
    "export TOKEN_YELLOW='" .. p.yellow .. "'",
    "export TOKEN_PURPLE='" .. p.purple .. "'",
    "export TOKEN_CYAN='" .. p.cyan .. "'",
    "export TOKEN_MUTED='" .. p.fg2 .. "'",
    '',
  }

  return {
    path = 'contrib/zsh/' .. appearance.slug .. '-' .. variant .. '.zsh',
    content = table.concat(lines, '\n'),
  }
end

-- Hermes skin API: https://github.com/NousResearch/hermes-agent/blob/main/hermes_cli/skin_engine.py
local function gen_hermes(p, variant, appearance)
  local name = appearance.slug .. '-' .. variant
  local lines = {
    '# Generated by scripts/gen_contrib.lua. Requires Nerd Fonts 3.',
    'name: ' .. json_encode(name),
    'colors:',
  }
  local colors = {
    { 'banner_text', p.fg0 },
    { 'prompt', p.fg0 },
    { 'status_bar_text', p.fg0 },
    { 'banner_dim', p.fg2 },
    { 'status_bar_dim', p.fg2 },
    { 'banner_border', p.fg3 },
    { 'input_rule', p.fg3 },
    { 'response_border', p.fg3 },
    { 'session_border', p.fg3 },
    { 'banner_title', p.accent },
    { 'ui_accent', p.accent },
    { 'status_bar_strong', p.accent },
    { 'banner_accent', p.accent2 },
    { 'ui_label', p.accent2 },
    { 'session_label', p.accent2 },
    { 'status_bar_bg', p.bg1 },
    { 'voice_status_bg', p.bg1 },
    { 'completion_menu_bg', p.bg1 },
    { 'completion_menu_meta_bg', p.bg1 },
    { 'selection_bg', p.sel },
    { 'completion_menu_current_bg', p.sel },
    { 'completion_menu_meta_current_bg', p.sel },
    { 'ui_ok', p.green },
    { 'status_bar_good', p.green },
    { 'ui_error', p.red },
    { 'status_bar_critical', p.red },
    { 'ui_warn', p.yellow },
    { 'status_bar_warn', p.yellow },
    -- `orange` holds a syntax role in most appearances, so it cannot signal a bad state.
    { 'status_bar_bad', p.red },
    { 'shell_dollar', p.blue },
  }
  for _, entry in ipairs(colors) do
    lines[#lines + 1] = '  ' .. entry[1] .. ': ' .. json_encode(entry[2])
  end
  -- nf-md-circle_slice_1 through nf-md-circle_slice_8; one empty wing pair
  -- suppresses the default decorations without triggering empty-list fallback.
  local faces = { '󰪞', '󰪟', '󰪠', '󰪡', '󰪢', '󰪣', '󰪤', '󰪥' }
  for i, face in ipairs(faces) do
    faces[i] = json_encode(face)
  end
  -- Keep Hermes' default logo and hero: the TUI sizes its session-details
  -- column from the hero artwork, so a single glyph makes it too narrow.
  extend_lines(lines, {
    'spinner:',
    '  waiting_faces: ' .. '[' .. table.concat(faces, ', ') .. ']',
    '  thinking_faces: ' .. '[' .. table.concat(faces, ', ') .. ']',
    '  thinking_verbs: ["thinking", "planning", "checking"]',
    '  wings: [["", ""]]',
    'branding:',
    '  agent_name: "Hermes Agent"',
    '  welcome: "Welcome to Hermes Agent! Type your message or /help for commands."',
    '  goodbye: "Goodbye! 󰛓"',
    '  response_label: " 󰛓 Hermes "',
    '  prompt_symbol: "󰅂"',
    '  help_header: "󰘥 Available Commands"',
    'tool_emojis:',
  })
  -- Nerd Fonts 3 md glyphs: console, magnify, file_document_outline,
  -- file_edit_outline, web, code_braces, image_outline, brain, calendar_clock.
  local icons = {
    { 'terminal', '󰆍' },
    { 'web_search', '󰍉' },
    { 'read_file', '󰧮' },
    { 'write_file', '󱇨' },
    { 'patch', '󱇨' },
    { 'search_files', '󰍉' },
    { 'web_extract', '󰖟' },
    { 'browser_navigate', '󰖟' },
    { 'execute_code', '󰅩' },
    { 'image_generate', '󰥶' },
    { 'memory', '󰧑' },
    { 'cronjob', '󰃰' },
  }
  for _, entry in ipairs(icons) do
    lines[#lines + 1] = '  ' .. entry[1] .. ': ' .. json_encode(entry[2])
  end
  lines[#lines + 1] = ''
  return {
    path = 'contrib/hermes/' .. name .. '.yaml',
    content = table.concat(lines, '\n'),
  }
end

-- ---------------------------------------------------------------------------
-- Main
-- ---------------------------------------------------------------------------

local function main()
  local files = {}
  local appearances = appearance_registry.all()

  for _, appearance in ipairs(appearances) do
    local palette_fn = require(appearance.palette)
    local dark = palette_fn('dark')
    local light = palette_fn('light')
    local dark_term = terminal.colors(dark, true, appearance.name)
    local light_term = terminal.colors(light, false, appearance.name)

    for _, variant in ipairs({ 'dark', 'light' }) do
      local p = variant == 'dark' and dark or light
      local term = variant == 'dark' and dark_term or light_term
      local profile = role_profile(p, variant, appearance)
      files[#files + 1] = gen_bat(p, variant, term, appearance)
      files[#files + 1] = gen_sublime(p, variant, term, appearance)
      files[#files + 1] = gen_gtksourceview(p, variant, term, appearance)
      files[#files + 1] = gen_blink(p, variant, term, appearance)
      files[#files + 1] = gen_carapace(p, variant, term, appearance)
      files[#files + 1] = gen_chatgpt(p, variant, appearance)
      files[#files + 1] = gen_emacs(p, variant, appearance, profile, heading_colors(p, profile), term)
      files[#files + 1] = gen_fzf(p, variant, term, appearance)
      files[#files + 1] = gen_fzf_zsh(p, variant, term, appearance)
      files[#files + 1] = gen_ghostty(p, variant, term, appearance)
      files[#files + 1] = gen_pi(p, variant, appearance)
      files[#files + 1] = gen_hermes(p, variant, appearance)
      files[#files + 1] = gen_kitty(p, variant, term, appearance)
      files[#files + 1] = gen_iterm2(p, variant, term, appearance)
      files[#files + 1] = gen_apple_terminal(p, variant, term, appearance)
      files[#files + 1] = gen_lazygit(p, variant, term, appearance)
      files[#files + 1] = gen_ripgrep(p, variant, term, appearance)
      files[#files + 1] = gen_starship(p, variant, term, appearance)
      files[#files + 1] = gen_tmux(p, variant, term, appearance)
      extend_lines(files, gen_tuicr(p, variant, appearance))
      files[#files + 1] = gen_xcode(p, variant, term, appearance)
      files[#files + 1] = gen_zsh(p, variant, term, appearance)
      files[#files + 1] = gen_vscode_theme(p, variant, term, appearance)
    end

    files[#files + 1] = gen_fish(dark, light, dark_term, light_term, appearance)
    files[#files + 1] = gen_delta(dark, light, dark_term, light_term, appearance)
    files[#files + 1] = gen_herdr(dark, light, appearance)
    files[#files + 1] = gen_windows_terminal(dark, light, dark_term, light_term, appearance)
    files[#files + 1] = gen_obsidian_theme(dark, light, appearance)
    files[#files + 1] = gen_obsidian_manifest(appearance)
  end

  files[#files + 1] = gen_vscode_package(appearances)

  for _, file in ipairs(files) do
    lib.validate_output_path(file.path)
  end

  local ok = true
  if verify then
    local expected = {}
    for _, file in ipairs(files) do
      expected[#expected + 1] = file.path
    end
    local actual = list_files('contrib')
    for _, path in ipairs(actual) do
      -- Refuse symlinked generated targets before comparing their contents.
      lib.validate_output_path(path)
    end
    for _, path in ipairs(unexpected_paths(actual, expected, { 'contrib/emacs/README.md' })) do
      io.stderr:write('unexpected: ' .. path .. '\n')
      ok = false
    end
  end
  for _, f in ipairs(files) do
    if not write_if_changed(f.path, f.content, verify) then
      ok = false
    end
  end

  if verify and not ok then
    io.stderr:write('contrib files are out of date. Run: make contrib\n')
    os.exit(1)
  end
end

main()
