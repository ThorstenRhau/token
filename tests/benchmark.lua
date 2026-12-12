vim.opt.runtimepath:append(vim.fn.getcwd())

-- The benchmark compiles into stdpath('cache')/token. `make benchmark` points
-- XDG_CACHE_HOME at a temporary directory and sets TOKEN_ISOLATED_CACHE.
if not vim.env.TOKEN_ISOLATED_CACHE then
  error('run `make benchmark`: compiling needs its temporary XDG_CACHE_HOME', 0)
end

local token = require('token')

local function median(values)
  table.sort(values)
  return values[math.ceil(#values / 2)]
end

local function run(config, colorscheme)
  local samples = {}
  local count
  for _ = 1, 31 do
    token.setup(config)
    local started = vim.uv.hrtime()
    token.load(colorscheme)
    samples[#samples + 1] = (vim.uv.hrtime() - started) / 1e6
    count = vim.tbl_count(vim.api.nvim_get_hl(0, {}))
  end
  return median(samples), count
end

local function label_for(appearance)
  return appearance.name == 'token' and 'classic' or (appearance.display_name:gsub('^Token ', ''))
end

local results = {}
local appearances = require('token.appearance').all()
for _, appearance in ipairs(appearances) do
  local filtered_ms, filtered_groups = run({}, appearance.name)
  results[appearance.name] = {
    filtered_ms = filtered_ms,
    filtered_groups = filtered_groups,
  }
end
token.setup({})
require('token.compile').compile()

for _, appearance in ipairs(appearances) do
  local compiled_ms, compiled_groups = run({}, appearance.name)
  results[appearance.name] = vim.tbl_extend('force', results[appearance.name], {
    compiled_ms = compiled_ms,
    compiled_groups = compiled_groups,
  })
end

for _, appearance in ipairs(appearances) do
  local all_ms, all_groups = run({ plugins = { all = true } }, appearance.name)
  results[appearance.name] = vim.tbl_extend('force', results[appearance.name], {
    all_ms = all_ms,
    all_groups = all_groups,
  })
end

for _, appearance in ipairs(appearances) do
  local result = results[appearance.name]
  local label = label_for(appearance)
  print(string.format('%s filtered warm reload: %.3f ms, %d groups', label, result.filtered_ms, result.filtered_groups))
end
for _, appearance in ipairs(appearances) do
  local result = results[appearance.name]
  local label = label_for(appearance)
  print(string.format('%s compiled warm reload: %.3f ms, %d groups', label, result.compiled_ms, result.compiled_groups))
end
for _, appearance in ipairs(appearances) do
  local result = results[appearance.name]
  local label = label_for(appearance)
  print(string.format('%s all-plugin warm reload: %.3f ms, %d groups', label, result.all_ms, result.all_groups))
end
token.setup({})
for _, appearance in ipairs(appearances) do
  local label = label_for(appearance)
  local dark_size = vim.uv.fs_stat(require('token.compile').path('dark', appearance.name)).size
  local light_size = vim.uv.fs_stat(require('token.compile').path('light', appearance.name)).size
  print(string.format('%s bytecode: dark %d bytes, light %d bytes', label, dark_size, light_size))
end
