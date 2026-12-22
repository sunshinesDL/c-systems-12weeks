--[[
nvim-checks.lua —— 在真实启动的 Neovim 里做端到端检查：
配置是否生效、插件是否与锁文件一致、语法解析器能否加载、语言服务器能否挂接并应答。

用法（脚本自己负责退出，外层不要再加 -c "qa!"）：
  timeout 330 nvim --headless -i NONE -c "luafile /path/to/nvim-checks.lua"

两个注意点：
  - 路径不要加引号。:luafile 不去掉引号，会把引号当成文件名的一部分。
  - 调用方必须用 timeout 包一层。脚本只在异步等待时有超时保护；
    一旦同步阻塞（例如等待输入的提示），脚本内的定时器不会触发，只能靠外层结束进程。

环境变量：
  NVIM_CHECKS_WORK    草稿目录。不给的话用临时目录，跑完删除。
  NVIM_CHECKS_ONLY    只跑这些组，逗号分隔：config plugins c lsp。不给就全跑。
  NVIM_CHECKS_REPORT  把结果同时写到这个文件。

输出：每项一行 "PASS|FAIL|SKIP  编号  说明"，最后一行 SUMMARY。退出码 0 表示全部通过。

设计上的两个取舍（和 nvim-config/RETROSPECTIVE.md 的结论一致）：
  - 等待一律用定时器轮询，让主循环真正运转；不用 vim.wait 阻塞。
  - 「没有报错」不算通过。每次都先发一个需要真实解析的请求（documentSymbol），
    确认服务器处理过这个文件，再看诊断。
]]

local uv = vim.uv
local schedule_wrap = vim.schedule_wrap

-- ---------------------------------------------------------------- 输出与收尾

local results = {}
local finished = false

local function emit(status, id, detail)
  table.insert(results, { status = status, id = id, detail = detail or "" })
  io.write(string.format("%-4s %-28s %s\n", status, id, detail or ""))
  io.stdout:flush()
end

local function pass(id, detail)
  emit("PASS", id, detail)
end

local function fail(id, detail)
  emit("FAIL", id, detail)
end

local function skip(id, detail)
  emit("SKIP", id, detail)
end

local work = os.getenv("NVIM_CHECKS_WORK")
local owns_work = work == nil or work == ""
if owns_work then
  work = vim.fn.tempname() .. "-nvim-checks"
end
vim.fn.mkdir(work, "p")
-- 草稿文件用完就删，而配置里开着 undofile：不关掉的话，~/.local/state/nvim/undo/ 里会留着它们的撤销文件
-- （2026-12-21 演练后核对参照机才发现）
vim.opt.undofile = false

local function finish()
  if finished then
    return
  end
  finished = true
  local n_pass, n_fail = 0, 0
  for _, r in ipairs(results) do
    if r.status == "PASS" then
      n_pass = n_pass + 1
    elseif r.status == "FAIL" then
      n_fail = n_fail + 1
    end
  end
  io.write(string.format("SUMMARY passed=%d failed=%d\n", n_pass, n_fail))
  io.stdout:flush()

  local report = os.getenv("NVIM_CHECKS_REPORT")
  if report and report ~= "" then
    local lines = {}
    for _, r in ipairs(results) do
      local extra = r.detail ~= "" and ("  -- " .. r.detail) or ""
      table.insert(lines, string.format("%-4s %s%s", r.status, r.id, extra))
    end
    table.insert(lines, string.format("SUMMARY passed=%d failed=%d", n_pass, n_fail))
    vim.fn.writefile(lines, report)
  end

  if owns_work then
    pcall(vim.fn.delete, work, "rf")
  end

  vim.schedule(function()
    if n_fail > 0 then
      vim.cmd("cquit 1")
    else
      vim.cmd("qa!")
    end
  end)
end

-- 兜底：不管卡在哪，300 秒后一定退出并报失败。
local watchdog = assert(uv.new_timer())
watchdog:start(300000, 0, schedule_wrap(function()
  if not finished then
    fail("watchdog", "检查在 300 秒内没有跑完，已中止")
    finish()
  end
end))

-- ---------------------------------------------------------------- 通用工具

-- 延迟执行的回调（定时器、LSP 应答）不在步骤函数的调用栈里，抛错时 pcall 接不到，
-- 整个检查会挂到超时。safe 把这类回调包起来：抛错就让当前步骤失败，然后继续往下走。
local current_done = nil
local function safe(fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then
      local msg = "回调抛错：" .. tostring(err)
      if current_done then
        current_done(msg)
      else
        fail("callback", msg)
      end
    end
  end
end

-- 顺序执行一组步骤。每个步骤 fn(done)：done(true, 说明) / done(错误信息) 。
-- 步骤抛错或超时都记为 FAIL，然后继续下一步，最后调 finish()。
local function run_steps(steps)
  local index = 0

  local function run_next()
    index = index + 1
    local step = steps[index]
    if not step then
      finish()
      return
    end

    local completed = false
    local timer = assert(uv.new_timer())
    timer:start(step.timeout or 60000, 0, schedule_wrap(function()
      if not completed then
        completed = true
        current_done = nil
        fail(step.id, "超时")
        run_next()
      end
    end))

    local function done(status, detail)
      if completed then
        return
      end
      completed = true
      current_done = nil
      timer:close()
      if status == true then
        pass(step.id, detail)
      elseif status == "skip" then
        skip(step.id, detail)
      else
        fail(step.id, tostring(status) .. (detail and ("：" .. tostring(detail)) or ""))
      end
      run_next()
    end
    current_done = done

    local ok, err = pcall(step.fn, done)
    if not ok and not completed then
      completed = true
      current_done = nil
      timer:close()
      fail(step.id, "抛错：" .. tostring(err))
      run_next()
    end
  end

  vim.schedule(run_next)
end

-- 每 200 毫秒查一次 cond，直到它返回 true 或超时。
local function wait_until(cond, timeout, cb)
  cb = safe(cb)
  local deadline = uv.now() + timeout
  local function check()
    local ok, met, extra = pcall(cond)
    if ok and met then
      return cb(true, extra)
    end
    if uv.now() >= deadline then
      local why = ok and "超时" or ("检查函数抛错：" .. tostring(met))
      return cb(false, why)
    end
    vim.defer_fn(check, 200)
  end
  check()
end

local function sleep(ms, cb)
  cb = safe(cb)
  local timer = assert(uv.new_timer())
  timer:start(ms, 0, schedule_wrap(function()
    timer:close()
    cb()
  end))
end

local function lsp_request(client, method, params, bufnr, timeout, cb)
  cb = safe(cb)
  local done = false
  local timer = assert(uv.new_timer())
  timer:start(timeout, 0, schedule_wrap(function()
    if not done then
      done = true
      cb(nil, method .. " 在 " .. timeout .. " 毫秒内没有应答")
    end
  end))
  client:request(method, params, function(err, result)
    if done then
      return
    end
    done = true
    timer:close()
    if err then
      return cb(nil, method .. " 返回错误：" .. tostring(err.message or err))
    end
    cb(result)
  end, bufnr)
end

-- 往草稿目录里写文件，父目录不存在就先建。
local function write_file(rel, lines)
  local path = work .. "/" .. rel
  local dir = path:match("^(.*)/[^/]*$")
  if dir and dir ~= "" then
    vim.fn.mkdir(dir, "p")
  end
  vim.fn.writefile(lines, path)
  return path
end

-- 打开草稿文件。用 :edit! 而不是 :edit：这份配置开着 'confirm'，
-- 当前缓冲区有未保存改动时 :edit 会弹「是否保存」的确认，无头模式下永远等不到输入。
local function open_file(rel, lines)
  local path = work .. "/" .. rel
  if lines then
    write_file(rel, lines)
  end
  vim.cmd({ cmd = "edit", bang = true, args = { path } })
  return vim.api.nvim_get_current_buf()
end

local function wait_attach(name, bufnr, timeout, cb)
  local started = uv.now()
  wait_until(function()
    return #vim.lsp.get_clients({ bufnr = bufnr, name = name }) > 0
  end, timeout, function(ok)
    if not ok then
      return cb(nil, name .. " 在 " .. timeout .. " 毫秒内没有挂接到缓冲区")
    end
    local client = vim.lsp.get_clients({ bufnr = bufnr, name = name })[1]
    cb(client, nil, uv.now() - started)
  end)
end

-- 关掉语言服务器并等它们退完，再删缓冲区。
-- 顺序不能反：先删缓冲区的话，Neovim 会当场强杀挂在上面服务器，
-- 消息里会留下「Client … quit with exit code 1」这类提示，看着像出了错。
-- 先发正常的关闭请求，服务器自己退出；5 秒内没退完的才强杀。
local function close_session(cb)
  for _, client in ipairs(vim.lsp.get_clients()) do
    client:stop()
  end
  wait_until(function()
    return #vim.lsp.get_clients() == 0
  end, 5000, function(all_stopped)
    if not all_stopped then
      for _, client in ipairs(vim.lsp.get_clients()) do
        client:stop(true)
      end
    end
    vim.cmd("silent! %bdelete!")
    if cb then
      vim.defer_fn(cb, all_stopped and 0 or 300)
    end
  end)
end

local function document_params(bufnr, line, character)
  return {
    textDocument = vim.lsp.util.make_text_document_params(bufnr),
    position = { line = line, character = character },
  }
end

local function list_contains(list, value)
  for _, v in ipairs(list) do
    if v == value then
      return true
    end
  end
  return false
end

local function one_line(text)
  return tostring(text):gsub("%s+", " ")
end

-- ---------------------------------------------------------------- 检查项

-- 期望启用的语言服务器。与 lua/plugins/lsp.lua 里的 servers 表一致。
local servers = {
  { name = "clangd", bin = "clangd" },
  { name = "ts_ls", bin = "typescript-language-server" },
  { name = "basedpyright", bin = "basedpyright-langserver" },
  { name = "gopls", bin = "gopls" },
  { name = "yamlls", bin = "yaml-language-server" },
  { name = "bashls", bin = "bash-language-server" },
  { name = "marksman", bin = "marksman" },
  { name = "html", bin = "vscode-html-language-server" },
  { name = "cssls", bin = "vscode-css-language-server" },
  { name = "jsonls", bin = "vscode-json-language-server" },
  { name = "taplo", bin = "taplo" },
}

local only = os.getenv("NVIM_CHECKS_ONLY")
local wanted = nil
if only and only ~= "" then
  wanted = {}
  for group in only:gmatch("[^,%s]+") do
    wanted[group] = true
  end
end

local steps = {}
local function add(group, id, fn, timeout)
  if wanted == nil or wanted[group] then
    table.insert(steps, { id = id, fn = fn, timeout = timeout })
  end
end

-- ---------- config：配置是否生效 ----------

add("config", "config:nvim-version", function(done)
  local v = vim.version()
  done(true, string.format("%d.%d.%d %s", v.major, v.minor, v.patch, tostring(v.prerelease ~= "" and v.prerelease or "stable")))
end)

add("config", "config:plugins-loaded", function(done)
  local stats = require("lazy").stats()
  if stats.count ~= 18 then
    return done("插件数是 " .. stats.count .. "，期望 18")
  end
  done(true, string.format("%d 个插件，当前已加载 %d 个", stats.count, stats.loaded))
end)

-- lsp 插件按需加载（打开文件时才加载）。这里显式加载一次，让 vim.lsp.enable 执行到。
add("config", "config:load-lsp-plugin", function(done)
  require("lazy").load({ plugins = { "nvim-lspconfig" } })
  sleep(500, function()
    done(true)
  end)
end)

for _, server in ipairs(servers) do
  add("config", "lsp:" .. server.name, function(done)
    if vim.fn.executable(server.bin) ~= 1 then
      return done("找不到可执行文件 " .. server.bin)
    end
    if not vim.lsp.is_enabled(server.name) then
      return done(server.bin .. " 在，但 " .. server.name .. " 没有被启用")
    end
    done(true, server.bin)
  end)
end

add("config", "clangd:flags", function(done)
  local cmd = vim.lsp.config.clangd and vim.lsp.config.clangd.cmd or {}
  for _, flag in ipairs({ "--header-insertion=never", "--function-arg-placeholders=false", "--fallback-style=llvm" }) do
    if not list_contains(cmd, flag) then
      return done("启动参数里缺少 " .. flag)
    end
  end
  done(true, table.concat(cmd, " "))
end)

add("config", "conform:c-cpp", function(done)
  require("lazy").load({ plugins = { "conform.nvim" } })
  sleep(500, function()
    local ok, conform = pcall(require, "conform")
    if not ok then
      return done("conform.nvim 没有加载：" .. tostring(conform))
    end
    for _, ft in ipairs({ "c", "cpp" }) do
      local list = conform.formatters_by_ft[ft]
      if type(list) ~= "table" or not list_contains(list, "clang-format") then
        return done(ft .. " 的格式化器不是 clang-format")
      end
    end
    if vim.fn.executable("clang-format") ~= 1 then
      return done("找不到 clang-format")
    end
    done(true, "c / cpp 保存时用 clang-format")
  end)
end)

-- ---------- plugins：插件版本与语法解析器 ----------

add("plugins", "plugins:lockfile", function(done)
  local lockfile = vim.fn.stdpath("config") .. "/lazy-lock.json"
  if vim.fn.filereadable(lockfile) ~= 1 then
    return done("读不到 " .. lockfile)
  end
  local lock = vim.fn.json_decode(table.concat(vim.fn.readfile(lockfile), "\n"))
  local spec = require("lazy.core.config").spec.plugins
  local matched, mismatched = 0, {}
  for name, entry in pairs(lock) do
    local plugin = spec[name]
    if not plugin then
      table.insert(mismatched, name .. "（不在插件列表里）")
    elseif vim.fn.isdirectory(plugin.dir .. "/.git") ~= 1 then
      table.insert(mismatched, name .. "（未安装）")
    else
      local head = vim.fn.system({ "git", "-C", plugin.dir, "rev-parse", "HEAD" }):gsub("%s+$", "")
      if vim.v.shell_error ~= 0 then
        table.insert(mismatched, name .. "（读不到 git HEAD）")
      elseif head == entry.commit then
        matched = matched + 1
      else
        table.insert(mismatched, string.format("%s（实际 %s，锁 %s）", name, head:sub(1, 7), tostring(entry.commit):sub(1, 7)))
      end
    end
  end
  if #mismatched > 0 then
    return done(string.format("%d/%d 一致；不一致：%s", matched, vim.tbl_count(lock), table.concat(mismatched, "、")))
  end
  done(true, string.format("%d 个插件的提交都与 lazy-lock.json 一致", matched))
end, 120000)

add("plugins", "treesitter:parsers", function(done)
  local plugin = require("lazy.core.config").spec.plugins["nvim-treesitter"]
  local list = plugin and plugin.opts and plugin.opts.ensure_installed
  if type(list) ~= "table" then
    return done("读不到 ensure_installed 列表")
  end
  local broken = {}
  for _, lang in ipairs(list) do
    -- 两条都要满足：文件在 nvim-treesitter 的目录里，并且能真的加载起来。
    -- 不能只调 language.add：Neovim 0.11 里解析器不存在时它不报错、只返回 nil，
    -- 用 pcall 包着永远「成功」，这一项就成了空检查（2026-12-15 实测）。
    if vim.fn.filereadable(vim.fn.stdpath("data") .. "/lazy/nvim-treesitter/parser/" .. lang .. ".so") ~= 1 then
      table.insert(broken, lang .. "（没有编译出来）")
    elseif not pcall(vim.treesitter.language.inspect, lang) then
      table.insert(broken, lang .. "（文件在，但加载不了）")
    end
  end
  if #broken > 0 then
    return done(string.format("%d/%d 可用；有问题：%s", #list - #broken, #list, table.concat(broken, "、")))
  end
  done(true, string.format("%d 个语法解析器全部已编译、可加载", #list))
end)

-- ---------- c：clangd 与 clang-format 的端到端行为 ----------

local c_ok = {
  "#include <stdio.h>",
  "#include <stdint.h>",
  "#include <stdlib.h>",
  "",
  "static int helper(int a) { return a + 1; }",
  "",
  "int main(void) {",
  "  return helper(1);",
  "}",
}
local C_HELPER_DEF_LINE = 4 -- 0 起算，上面第 5 行
local C_MAIN_BODY_LINE = 7 -- 0 起算，上面第 8 行

local c_buf = nil
local c_client = nil

add("c", "c:attach", function(done)
  c_buf = open_file("c/ok.c", c_ok)
  if vim.bo[c_buf].filetype ~= "c" then
    return done("filetype 是 " .. vim.bo[c_buf].filetype)
  end
  wait_attach("clangd", c_buf, 60000, function(client, err, ms)
    if not client then
      return done(err)
    end
    c_client = client
    done(true, string.format("%d 毫秒挂接，偏移编码 %s", ms, client.offset_encoding))
  end)
end)

add("c", "c:highlight", function(done)
  if vim.treesitter.highlighter.active[c_buf] == nil then
    return done("C 文件上没有 treesitter 高亮")
  end
  done(true, "treesitter 高亮已挂载")
end)

-- 标准库头文件能不能解析。先发 documentSymbol 确认 clangd 处理过这个文件，再看诊断。
add("c", "c:headers", function(done)
  lsp_request(c_client, "textDocument/documentSymbol", document_params(c_buf), c_buf, 30000, function(result, err)
    if not result then
      return done(err)
    end
    sleep(800, function()
      local diags = vim.diagnostic.get(c_buf)
      local problems = {}
      for _, d in ipairs(diags) do
        if d.severity == vim.diagnostic.severity.ERROR then
          table.insert(problems, d.message)
        end
      end
      if #problems > 0 then
        return done(#diags .. " 条诊断，其中错误：" .. one_line(table.concat(problems, " / ")))
      end
      done(true, string.format("stdio.h / stdint.h / stdlib.h 都能解析，无错误诊断（共 %d 条）", #diags))
    end)
  end)
end)

add("c", "c:definition", function(done)
  local line = vim.api.nvim_buf_get_lines(c_buf, C_MAIN_BODY_LINE, C_MAIN_BODY_LINE + 1, false)[1]
  local col = line:find("helper(", 1, true)
  if not col then
    return done("样例文件里找不到 helper( 的调用")
  end
  local params = document_params(c_buf, C_MAIN_BODY_LINE, col - 1)
  lsp_request(c_client, "textDocument/definition", params, c_buf, 30000, function(result, err)
    if not result then
      return done(err)
    end
    local loc = vim.islist(result) and result[1] or result
    if not loc or not loc.range then
      return done("返回里没有位置信息")
    end
    local target = loc.range.start.line
    if target ~= C_HELPER_DEF_LINE then
      return done("跳到了第 " .. (target + 1) .. " 行，期望第 " .. (C_HELPER_DEF_LINE + 1) .. " 行")
    end
    done(true, "光标在 main 里的 helper 上，跳转定义落在第 " .. (target + 1) .. " 行的函数定义上")
  end)
end)

add("c", "c:completion", function(done)
  local text = "  hel"
  vim.api.nvim_buf_set_lines(c_buf, C_MAIN_BODY_LINE, C_MAIN_BODY_LINE + 1, false, { text })
  local found, problem = nil, nil
  local tries = 0
  local function attempt()
    tries = tries + 1
    lsp_request(c_client, "textDocument/completion", document_params(c_buf, C_MAIN_BODY_LINE, #text), c_buf, 30000, function(result, err)
      local items = result and (vim.islist(result) and result or result.items) or nil
      if not items then
        problem = err or "返回里没有候选项"
      else
        local seen = {}
        for _, item in ipairs(items) do
          -- 关掉参数占位符后，标签就是函数名本身（不带括号），签名在 detail 字段里。
          -- clangd 为了让 detail 列对齐，会在标签前面补空格，所以去掉首尾空白后再比较。
          local label = tostring(item.label):match("^%s*(.-)%s*$")
          if label == "helper" then
            found = item
          end
          seen[#seen + 1] = tostring(item.label):gsub(".", function(c)
            return string.format("%02X ", c:byte())
          end) .. "→" .. one_line(tostring(item.insertText))
        end
        if found then
          problem = nil
        else
          problem = #items .. " 个候选里没有 helper：" .. table.concat(seen, "，")
        end
      end
      if found or tries >= 6 then
        vim.api.nvim_buf_set_lines(c_buf, C_MAIN_BODY_LINE, C_MAIN_BODY_LINE + 1, false, { c_ok[C_MAIN_BODY_LINE + 1] })
        if not found then
          return done(problem)
        end
        -- 参数占位符的样子是 ${1:参数名}。helper($0) 里的 $0 只是「光标落在括号里」的跳转点，不算。
        local insert = one_line(tostring(found.insertText or found.label))
        if insert:find("${", 1, true) then
          return done("候选里带了参数占位符：" .. insert)
        end
        return done(true, string.format("输入 hel 能补出 helper，插入 %s，无参数占位符（第 %d 次请求命中）", insert, tries))
      end
      sleep(1000, attempt)
    end)
  end
  sleep(1000, attempt)
end)

add("c", "c:diagnostics", function(done)
  vim.api.nvim_buf_set_lines(c_buf, C_MAIN_BODY_LINE, C_MAIN_BODY_LINE + 1, false, { "  return undefined_function(1);" })
  wait_until(function()
    for _, d in ipairs(vim.diagnostic.get(c_buf)) do
      if d.severity == vim.diagnostic.severity.ERROR and d.message:find("undefined_function", 1, true) then
        return true, one_line(d.message)
      end
    end
    return false
  end, 30000, function(ok, detail)
    if not ok then
      local all = {}
      for _, d in ipairs(vim.diagnostic.get(c_buf)) do
        table.insert(all, d.message)
      end
      return done(detail .. "；当前诊断：" .. one_line(table.concat(all, " / ")))
    end
    done(true, "调用了未声明的函数，收到错误诊断：" .. detail)
  end)
end)

local c_messy = {
  "#include <stdio.h>",
  "static int   helper( int a ) { return a+1; }",
  'int main( void ){ int x=helper( 3 ); printf("%d\\n",x); return 0; }',
}

add("c", "c:format-api", function(done)
  require("lazy").load({ plugins = { "conform.nvim" } })
  sleep(500, function()
    local buf = open_file("c/format_api.c", c_messy)
    local ok, err = pcall(function()
      require("conform").format({ bufnr = buf, async = false, formatters = { "clang-format" }, timeout_ms = 10000 })
    end)
    if not ok then
      return done("conform.format 抛错：" .. one_line(err))
    end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    if list_contains(lines, "  int x = helper(3);") and list_contains(lines, "  return 0;") and #lines == 7 then
      return done(true, "缩进 2 空格、拆成 7 行（LLVM 风格）")
    end
    done("格式化结果不符合预期：" .. one_line(table.concat(lines, "⏎")))
  end)
end)

add("c", "c:format-on-save", function(done)
  local path = work .. "/c/format_save.c"
  local buf = open_file("c/format_save.c", c_messy)
  local ok, err = pcall(vim.cmd, "silent! write")
  if not ok then
    return done("保存失败：" .. one_line(err))
  end
  wait_until(function()
    local on_disk = vim.fn.readfile(path)
    return list_contains(on_disk, "  int x = helper(3);"), one_line(table.concat(on_disk, "⏎"))
  end, 10000, function(passed, detail)
    if not passed then
      return done("保存后磁盘上的内容没有按预期格式化：" .. tostring(detail))
    end
    if vim.bo[buf].modified then
      return done("文件已格式化，但缓冲区仍标记为已修改")
    end
    done(true, "直接 :write，磁盘上的文件被格式化")
  end)
end)

-- ---------- lsp：其余 10 个语言服务器逐个挂接、应答 ----------

-- 每个样例都要能返回至少一个 documentSymbol。带 type_error 的三个（本机的三种主力语言）
-- 额外要求：把字符串赋给数字类型的变量，必须收到一条错误诊断，且 message 含 type_error。
-- type_error 取各服务器报错原话里跨版本稳定的片段，不要取完整句子（措辞随版本变）。
local samples = {
  { name = "ts_ls", file = "sample.ts", type_error = "not assignable", lines = {
    "export function greet(name: string) {",
    '  return "Hello, " + name;',
    "}",
    'const x: number = "not a number";',
  } },
  { name = "basedpyright", file = "sample.py", type_error = '"int"', lines = {
    "def greet(name: str) -> str:",
    '    return "Hello, " + name',
    "",
    "",
    'x: int = "not a number"',
  } },
  { name = "gopls", file = "sample.go", type_error = "cannot use", lines = {
    "package main",
    "",
    'import "fmt"',
    "",
    "func main() {",
    '\tfmt.Println("hi")',
    "}",
    "",
    'var x int = "s"',
  } },
  { name = "yamlls", file = "sample.yaml", lines = { "a: 1", "b:", "  - x", "  - y" } },
  { name = "bashls", file = "sample.sh", lines = { "#!/bin/bash", "echo hi", "", "myfunc() {", "  local v=1", "}" } },
  { name = "marksman", file = "sample.md", lines = { "# Title", "", "## Section", "", "[link](https://example.com)" } },
  { name = "html", file = "sample.html", lines = {
    "<!doctype html>",
    "<html><body><p>hi</p></body></html>",
  } },
  { name = "cssls", file = "sample.css", lines = { "a {", "  color: red;", "}", "", ".cls {", "  margin: 0;", "}" } },
  { name = "jsonls", file = "sample.json", lines = { '{"a": 1,', ' "b": [true, null]}' } },
  { name = "taplo", file = "sample.toml", lines = { "a = 1", "", "[t]", 'b = "x"' } },
}

-- 服务器刚挂接时还没分析完文件，这时发 documentSymbol 会应答空列表。轮询到它返回符号为止。
local function wait_symbols(client, buf, timeout, cb)
  local deadline = uv.now() + timeout
  local last_err = nil
  local function attempt()
    lsp_request(client, "textDocument/documentSymbol", document_params(buf), buf, 15000, function(result, err)
      -- LSP 规范里这个方法的返回值本身就是数组：要么是带层级的 DocumentSymbol，要么是平铺的 SymbolInformation
      local symbols = result or {}
      if not vim.islist(symbols) then
        symbols = symbols.documentSymbol or symbols.symbolInformation or {}
      end
      last_err = err
      if #symbols > 0 then
        return cb(#symbols, nil)
      end
      if uv.now() >= deadline then
        return cb(nil, err or (timeout / 1000 .. " 秒内 documentSymbol 一直返回空"))
      end
      sleep(500, attempt)
    end)
  end
  attempt()
end

local function wait_type_error(buf, fragment, timeout, cb)
  wait_until(function()
    for _, d in ipairs(vim.diagnostic.get(buf)) do
      if d.severity == vim.diagnostic.severity.ERROR and d.message:find(fragment, 1, true) then
        return true, one_line(d.message)
      end
    end
    return false
  end, timeout, cb)
end

for _, sample in ipairs(samples) do
  add("lsp", "lsp:" .. sample.name, function(done)
    close_session(function()
      write_file("go.mod", { "module example.com/tmp", "", "go 1.27" })
      -- taplo 只在有项目标记（taplo.toml 或 git 仓库）的目录里工作，单独的 TOML 文件会被它标记为
      -- 「已排除」，这是 nvim-lspconfig 给它的默认行为。所以给样例目录放一个 taplo.toml。
      write_file("lsp/taplo.toml", { "# 仅为让 taplo 把这个目录当作项目；不配置任何规则" })
      local buf = open_file("lsp/" .. sample.file, sample.lines)
      wait_attach(sample.name, buf, 60000, function(client, err, ms)
        if not client then
          return done(err)
        end
        wait_symbols(client, buf, 30000, function(n_symbols, sym_err)
          if not n_symbols then
            return done(string.format("%d 毫秒挂接；%s", ms, sym_err or "documentSymbol 没有返回符号"))
          end
          if not sample.type_error then
            return done(true, string.format("%d 毫秒挂接；documentSymbol 返回 %d 个符号", ms, n_symbols))
          end
          wait_type_error(buf, sample.type_error, 30000, function(ok)
            if not ok then
              return done(string.format("%d 毫秒挂接；%d 个符号；但 30 秒内没有收到类型不匹配的错误诊断", ms, n_symbols))
            end
            done(true, string.format("%d 毫秒挂接；%d 个符号；类型不匹配被报出来", ms, n_symbols))
          end)
        end)
      end)
    end)
  end, 150000)
end

add("config", "config:messages", function(done)
  close_session(function()
    local out = vim.api.nvim_exec2("messages", { output = true }).output
    local errors = {}
    for line in out:gmatch("[^\n]+") do
      if line:match("^E%d+") or line:match("Error detected") then
        table.insert(errors, line)
      end
    end
    if #errors > 0 then
      return done("启动过程中有报错：" .. one_line(table.concat(errors, " / ")))
    end
    done(true, "启动过程中没有报错")
  end)
end)

-- ---------------------------------------------------------------- 开跑

local ok, err = pcall(run_steps, steps)
if not ok then
  fail("run_steps", tostring(err))
  finish()
end
