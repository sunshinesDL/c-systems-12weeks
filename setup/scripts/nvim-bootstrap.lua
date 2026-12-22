--[[
nvim-bootstrap.lua —— 首次引导的最后一步：让 Neovim 呆到该装的都装完，再退出。

为什么需要它：语法解析器是 nvim-treesitter 在启动之后异步下载、编译的。无头模式下如果启动完
就退出（nvim --headless "+Lazy! restore" +qa），任务刚开始就被杀掉，一个解析器都不会留下
（2026-12-15 实测：18 个插件 28 秒装完，解析器 0 个）。:TSUpdateSync 不带参数只更新
「已经装了」的解析器，这时它什么都不做。

本脚本每秒检查一次配置里 ensure_installed 列出的解析器是否都能加载，齐了才退出。
顺带把补全插件（blink.cmp）加载起来，让它去下载模糊匹配的预编译库；下不到不算失败，
它会回退到纯 Lua 实现，之后第一次进插入模式时会再试。

用法（脚本自己负责退出，外面用 timeout 包一层）：
  NVIM_BOOTSTRAP_SCRIPT=/path/to/nvim-bootstrap.lua nvim --headless -c "lua dofile(os.getenv('NVIM_BOOTSTRAP_SCRIPT'))"

环境变量：NVIM_BOOTSTRAP_TIMEOUT  最多等多少秒，默认 900
退出码：0 全部就绪；1 超时，或有的解析器一直装不上（会列出是哪些）。
]]

local uv = vim.uv
local t0 = uv.hrtime()
local TIMEOUT = tonumber(os.getenv("NVIM_BOOTSTRAP_TIMEOUT") or "") or 900
local finished = false

local function elapsed()
  return math.floor((uv.hrtime() - t0) / 1e9)
end

local function out(msg)
  io.write(msg .. "\n")
  io.stdout:flush()
end

local function finish(ok, why)
  if finished then
    return
  end
  finished = true
  out(string.format("BOOTSTRAP %s: %s（共 %d 秒）", ok and "OK" or "FAIL", why, elapsed()))
  vim.cmd(ok and "qa!" or "cquit 1")
end

-- 兜底：轮询要是停了（比如被一个卡住的同步命令挡住），到点也一定退出
uv.new_timer():start((TIMEOUT + 120) * 1000, 0, vim.schedule_wrap(function()
  finish(false, "超出兜底时限")
end))

-- 语法解析器清单来自配置本身
local ts = require("lazy.core.config").spec.plugins["nvim-treesitter"]
local parsers = (ts and ts.opts and ts.opts.ensure_installed) or {}
if #parsers == 0 then
  finish(false, "读不到 nvim-treesitter 的 ensure_installed 列表")
  return
end

-- 判断一个解析器装好了没有，要同时满足两条：文件在 nvim-treesitter 的目录里，并且能真的加载起来。
-- 不能只调 vim.treesitter.language.add：在 Neovim 0.11 里，解析器不存在时它不报错、只返回 nil，
-- 用 pcall 包着永远是「成功」（2026-12-15 实测：3 个解析器缺着，照样被判成就绪）。
local parser_dir = vim.fn.stdpath("data") .. "/lazy/nvim-treesitter/parser"
local function parser_ready(lang)
  if vim.fn.filereadable(parser_dir .. "/" .. lang .. ".so") ~= 1 then
    return false
  end
  return (pcall(vim.treesitter.language.inspect, lang))
end

local function missing_parsers()
  local missing = {}
  for _, lang in ipairs(parsers) do
    if not parser_ready(lang) then
      missing[#missing + 1] = lang
    end
  end
  return missing
end

-- 补全的模糊匹配库：blink.cmp 加载时会去 GitHub 下载 target/release/*.so
pcall(function()
  require("lazy").load({ plugins = { "blink.cmp" } })
end)
local fuzzy_dir = vim.fn.stdpath("data") .. "/lazy/blink.cmp/target/release"
local function fuzzy_ready()
  return #vim.fn.glob(fuzzy_dir .. "/*.so", false, true) > 0
end

local last_report = -100
local last_done = -1
local last_progress_at = 0
local sync_tries = 0
local parsers_done_at = nil
local STALL = 120 -- 连续这么多秒没有新解析器装好，就认为异步安装停了
local SYNC_MAX = 3 -- 同步安装最多试几次

local function check()
  if finished then
    return
  end
  local missing = missing_parsers()
  local done = #parsers - #missing
  local now = elapsed()

  if #missing == 0 then
    parsers_done_at = parsers_done_at or now
    -- 解析器齐了之后，最多再给模糊匹配库 20 秒
    if fuzzy_ready() or now - parsers_done_at >= 20 then
      local fuzzy = fuzzy_ready() and "已下载" or "没下到（会回退到纯 Lua 实现，之后第一次进插入模式时会再试）"
      return finish(true, string.format("%d 个语法解析器全部就绪；补全的模糊匹配库%s", #parsers, fuzzy))
    end
  elseif now >= TIMEOUT then
    return finish(false, "超时，还有 " .. #missing .. " 个解析器没装上：" .. table.concat(missing, " "))
  end

  if done ~= last_done then
    last_done, last_progress_at = done, now
  end

  -- 迟迟没有进展，两种情况：异步安装压根没启动；或者它已经跑完，但有几个下载中断了
  -- （实测过：经代理下载 luadoc 的压缩包时断了，gzip 报 crc error，nvim-treesitter 记为失败后不再重试）。
  -- 这时改为同步安装缺的这些，同步安装要么装上，要么给出明确的报错。
  if now - last_progress_at >= STALL then
    if sync_tries >= SYNC_MAX then
      return finish(false, "解析器装不上，同步安装试了 " .. SYNC_MAX .. " 次还是缺：" .. table.concat(missing, " ")
        .. "。多半是下载中断或网络不通，见 HANDOFF.md 的「验收不过怎么办」")
    end
    sync_tries = sync_tries + 1
    last_progress_at = now
    out(string.format("%d 秒没有进展，第 %d 次改为同步安装：%s", STALL, sync_tries, table.concat(missing, " ")))
    vim.defer_fn(function()
      local ok, err = pcall(vim.cmd, "TSUpdateSync " .. table.concat(missing, " "))
      out(ok and "  同步安装结束，继续核对" or ("  同步安装出错：" .. tostring(err)))
      check()
    end, 200)
    return
  end

  if now - last_report >= 10 or done ~= last_done then
    last_report = now
    out(string.format("解析器 %d/%d，已等 %d 秒", done, #parsers, now))
  end
  vim.defer_fn(check, 1000)
end

vim.defer_fn(check, 1500)
