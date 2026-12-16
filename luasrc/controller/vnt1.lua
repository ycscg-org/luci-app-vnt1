
module("luci.controller.vnt1", package.seeall)

----------------------------------------------------------------------------
-- 版本号读取辅助
--   原写法把版本号缓存在 /tmp/vnt1.tag，再用 shell 的 [ -s ] 判断缓存是否可用。
--   [ -s ] 只看“文件大小不为 0”，而一个只含换行符的空值文件大小为 1 字节，
--   同样满足 -s。于是当第一次读取时二进制还没就绪（刚装好插件、客户端尚未启动
--   或程序还在下载），写进缓存的空值就会被永久当成有效值，页面上的“当前版本”
--   再也刷新不出来。这里改为按“内容是不是版本号”判断；取不到值时清掉缓存，
--   下一轮重新探测，避免落在一个空值上。
----------------------------------------------------------------------------

-- 去空白并校验；只接受形如 1.2.16 / v1.2.16 的版本号，空值和“？”等占位符返回 nil
local function clean_ver(v)
	if not v then return nil end
	v = tostring(v):gsub("%s", "")
	if not v:match("^v?%d+%.%d+") then return nil end
	v = v:gsub("[^%w%.%-]", "")
	if v == "" then return nil end
	return v
end

-- 读取版本缓存文件，内容确实是个版本号才返回，否则视为无缓存
local function read_ver_cache(path)
	local f = io.open(path, "r")
	if not f then return nil end
	local c = f:read("*all")
	f:close()
	return clean_ver(c)
end

-- 探测某个二进制的版本号；flags 由调用方指定尝试顺序（客户端用 -h，服务端用 -V）
local function probe_ver(bin, flags)
	local sys = require "luci.sys"
	bin = tostring(bin or ""):gsub("%s", ""):gsub("['\"`$;&|]", "")
	if bin == "" then return nil end
	-- 二进制不存在或无执行权限时直接放弃，不产生空缓存
	if sys.call("test -x '" .. bin .. "'") ~= 0 then return nil end
	for _, flag in ipairs(flags) do
		local out = sys.exec(bin .. " " .. flag .. " 2>&1") or ""
		-- 1) 帮助/版本输出里的 version 行，如 version:1.2.16
		for line in out:gmatch("[^\r\n]+") do
			local m = line:match("[vV]ersion[:：]%s*(%S+)")
			if m then
				local v = clean_ver(m)
				if v then return v end
			end
		end
		-- 2) 整行就是一个版本号，如 1.2.16
		for line in out:gmatch("[^\r\n]+") do
			local m = line:match("^%s*v?%d+%.%d+[%w%.%-]*%s*$")
			if m then
				local v = clean_ver(m)
				if v then return v end
			end
		end
		-- 3) 兜底：输出里形如 1.2.16 的独立词
		for tok in out:gmatch("%S+") do
			if tok:match("^v?%d+%.%d+[%w%.%-]*$") then
				local v = clean_ver(tok)
				if v then return v end
			end
		end
	end
	return nil
end

-- 取版本号：缓存有效就直接用，否则重新探测；探测不到清掉缓存并返回“未知”
local function get_ver(cache, bin, flags, altbins)
	local sys = require "luci.sys"
	local v = read_ver_cache(cache)
	if v then return v end
	local cands = { bin }
	for _, b in ipairs(altbins or {}) do
		table.insert(cands, b)
	end
	for _, b in ipairs(cands) do
		v = probe_ver(b, flags)
		if v then
			sys.call("printf '%s' '" .. v .. "' > " .. cache)
			return v
		end
	end
	sys.call("rm -f " .. cache)
	return "未知"
end

function index()
	if not nixio.fs.access("/etc/config/vnt1") then
		return
	end
	
 entry({"admin", "vpn", "vnt1"}, alias("admin", "vpn", "vnt1", "vnt1"),_("VNT"), 44).dependent = true
	entry({"admin", "vpn", "vnt1", "vnt1"}, cbi("vnt1"),_("VNT"), 45).leaf = true
	entry({"admin", "vpn",  "vnt1",  "vnt1_log"}, form("vnt1_log"),_("客户端日志"), 46).leaf = true
	entry({"admin", "vpn", "vnt1", "get_log"}, call("get_log")).leaf = true
	entry({"admin", "vpn", "vnt1", "clear_log"}, call("clear_log")).leaf = true
	entry({"admin", "vpn", "vnt1", "vnt1_log2"}, form("vnt1_log2"),_("服务端日志"), 47).leaf = true
	entry({"admin", "vpn", "vnt1", "get_log2"}, call("get_log2")).leaf = true
	entry({"admin", "vpn", "vnt1", "clear_log2"}, call("clear_log2")).leaf = true
	entry({"admin", "vpn", "vnt1", "status"}, call("act_status")).leaf = true
	entry({"admin", "vpn", "vnt1", "vnt_info"}, call("vnt_info")).leaf = true
        entry({"admin", "vpn", "vnt1", "vnt_all"}, call("vnt_all")).leaf = true
        entry({"admin", "vpn", "vnt1", "vnt_list"}, call("vnt_list")).leaf = true
        entry({"admin", "vpn", "vnt1", "vnt_route"}, call("vnt_route")).leaf = true
        entry({"admin", "vpn", "vnt1", "vnt_cmd"}, call("vnt_cmd")).leaf = true
end

function act_status()
	local e = {}
	local sys  = require "luci.sys"
	local uci  = require "luci.model.uci".cursor()
	local port = tonumber(uci:get_first("vnt1", "vnts", "web_port"))
        e.port = (port or 29870)
	local web = tonumber(uci:get_first("vnt1", "vnts", "web"))
        e.web = (web or 0)
	e.crunning = luci.sys.call("pgrep vnt-cli >/dev/null") == 0
	e.srunning = luci.sys.call("pgrep vnts >/dev/null") == 0
	e.wdrunning = luci.sys.call("pgrep -f vnt1-watchdog >/dev/null") == 0
	local tagfile = io.open("/tmp/vnt1_time", "r")
        if tagfile then
	local tagcontent = tagfile:read("*all")
	tagfile:close()
	if tagcontent and tagcontent ~= "" then
        os.execute("start_time=$(cat /tmp/vnt1_time) && time=$(($(date +%s)-start_time)) && day=$((time/86400)) && [ $day -eq 0 ] && day='' || day=${day}天 && time=$(date -u -d @${time} +'%H小时%M分%S秒') && echo $day $time > /tmp/command_vnt1 2>&1")
        local command_output_file = io.open("/tmp/command_vnt1", "r")
        if command_output_file then
            e.vntsta = command_output_file:read("*all")
            command_output_file:close()
        end
	end
	end
        local command2 = io.popen('test ! -z "`pidof vnt-cli`" && (top -b -n1 | grep -E "$(pidof vnt-cli)" 2>/dev/null | grep -v grep | awk \'{for (i=1;i<=NF;i++) {if ($i ~ /vnt-cli/) break; else cpu=i}} END {print $cpu}\')')
	e.vntcpu = command2:read("*all")
	command2:close()
        local command3 = io.popen("test ! -z `pidof vnt-cli` && (cat /proc/$(pidof vnt-cli | awk '{print $NF}')/status | grep -w VmRSS | awk '{printf \"%.2f MB\", $2/1024}')")
	e.vntram = command3:read("*all")
	command3:close()
	local stagfile = io.open("/tmp/vnt1s_time", "r")
	if stagfile then
	local stagcontent = stagfile:read("*all")
	stagfile:close()
	if stagcontent and stagcontent ~= "" then
        os.execute("start_time=$(cat /tmp/vnt1s_time) && time=$(($(date +%s)-start_time)) && day=$((time/86400)) && [ $day -eq 0 ] && day='' || day=${day}天 && time=$(date -u -d @${time} +'%H小时%M分%S秒') && echo $day $time > /tmp/command_vnt11s 2>&1")
        local command_output_file2 = io.open("/tmp/command_vnt11s", "r")
        if command_output_file2 then
            e.vntsta2 = command_output_file2:read("*all")
            command_output_file2:close()
	end
	end
	end
        local command5 = io.popen('test ! -z "`pidof vnts`" && (top -b -n1 | grep -E "$(pidof vnts)" 2>/dev/null | grep -v grep | awk \'{for (i=1;i<=NF;i++) {if ($i ~ /vnts/) break; else cpu=i}} END {print $cpu}\')')
	e.vntscpu = command5:read("*all")
	command5:close()
        local command6 = io.popen("test ! -z `pidof vnts` && (cat /proc/$(pidof vnts | awk '{print $NF}')/status | grep -w VmRSS | awk '{printf \"%.2f MB\", $2/1024}')")
	e.vntsram = command6:read("*all")
	command6:close()
	e.vnttag = get_ver("/tmp/vnt1.tag", uci:get_first("vnt1", "vnt-cli", "clibin"), {"-h", "--version", "-V"}, {"/usr/bin/vnt-cli", "/tmp/vnt-cli"})
        local command8 = io.popen("([ -s /tmp/vnt1new.tag ] && cat /tmp/vnt1new.tag ) || ( curl -L -k -s --connect-timeout 3 --user-agent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/117.0.0.0 Safari/537.36' https://api.github.com/repos/vnt-dev/vnt/releases/latest | grep tag_name | sed 's/[^0-9.]*//g' >/tmp/vnt1new.tag && cat /tmp/vnt1new.tag )")
	e.vntnewtag = command8:read("*all")
	command8:close()
	e.vntstag = get_ver("/tmp/vnt1s.tag", uci:get_first("vnt1", "vnts", "vntsbin"), {"-V", "--version", "-h"}, {"/usr/bin/vnts", "/tmp/vnts"})
        local command0 = io.popen("([ -s /tmp/vnt1snew.tag ] && cat /tmp/vnt1snew.tag ) || ( curl -L -k -s --connect-timeout 3 --user-agent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/117.0.0.0 Safari/537.36' https://api.github.com/repos/vnt-dev/vnts/releases/latest | grep tag_name | sed 's/[^0-9.]*//g' >/tmp/vnt1snew.tag ; cat /tmp/vnt1snew.tag )")
	e.vntsnewtag = command0:read("*all")
	command0:close()

	luci.http.prepare_content("application/json")
	luci.http.write_json(e)
end

function get_log()
    local log = ""
    local files = {"/tmp/vnt1-cli.log"}
    for i, file in ipairs(files) do
        if luci.sys.call("[ -f '" .. file .. "' ]") == 0 then
            log = log .. luci.sys.exec("cat " .. file)
        end
    end
    luci.http.write(log)
end

function clear_log()
	luci.sys.call("rm -rf /tmp/vnt1-cli*.log")
end

function get_log2()
	local log2 = ""
    local files = {"/tmp/vnt1s.log"}
    for i, file in ipairs(files) do
        if luci.sys.call("[ -f '" .. file .. "' ]") == 0 then
            log2 = log2 .. luci.sys.exec("cat " .. file)
        end
    end
    luci.http.write(log2)
end

function clear_log2()
	luci.sys.call("rm -rf /tmp/vnt1s*.log")
end

function vnt_info()
  os.execute("rm -rf /tmp/vnt1-cli_info")
  local info = luci.sys.exec("$(uci -q get vnt1.@vnt-cli[0].clibin) --info 2>&1")
  info = info:gsub("Connection status", "连接状态")
  info = info:gsub("Virtual ip", "虚拟IP")
  info = info:gsub("Virtual gateway", "虚拟网关")
  info = info:gsub("Virtual netmask", "虚拟网络掩码")
  info = info:gsub("NAT type", "NAT类型")
  info = info:gsub("Relay server", "服务器地址")
  info = info:gsub("Public ips", "外网IP")
  info = info:gsub("Local addr", "WAN口IP")

  luci.http.prepare_content("application/json")
  luci.http.write_json({ info = info })
end

function vnt_all()
  os.execute("rm -rf /tmp/vnt1-cli_all")
  local all = luci.sys.exec("$(uci -q get vnt1.@vnt-cli[0].clibin) --all 2>&1")
  all = all:gsub("Virtual Ip", "虚拟IP")
  all = all:gsub("NAT Type", "NAT类型")
  all = all:gsub("Public Ips", "外网IP")
  all = all:gsub("Local Ip", "WAN口IP")
  local rows = {} 
  for line in all:gmatch("[^\r\n]+") do
    local cols = {} 
    for col in line:gmatch("%S+") do
      table.insert(cols, col)
    end
    table.insert(rows, cols) 
  end

 local html_table = "<table>"
for i, row in ipairs(rows) do
  html_table = html_table .. "<tr>"
  for j, col in ipairs(row) do
 
    local colors = {"#FFA500", "#800000", "#0000FF", "#3CB371", "#00BFFF", "#DAA520", "#48D1CC", "#6600CC", "#2F4F4F"}
    local color = colors[(j % 9) + 1] 
    html_table = html_table .. "<td><font color='" .. color .. "'>" .. col .. "</font></td>"
  end
  html_table = html_table .. "</tr>"
end
html_all = html_table .. "</table>"

  luci.http.prepare_content("application/json")
  luci.http.write_json({ all = html_all })
end

function vnt_route()
 os.execute("rm -rf /tmp/vnt1-cli_route")
  local route = luci.sys.exec("$(uci -q get vnt1.@vnt-cli[0].clibin) --route 2>&1")
  route = route:gsub("Next Hop", "下一跳地址")
  route = route:gsub("Interface", "连接地址")
  local rows = {} 
  for line in route:gmatch("[^\r\n]+") do
    local cols = {} 
    for col in line:gmatch("%S+") do
      table.insert(cols, col)
    end
    table.insert(rows, cols) 
  end

 local html_table = "<table>"
for i, row in ipairs(rows) do
  html_table = html_table .. "<tr>"
  for j, col in ipairs(row) do
 
    local colors = {"#FFA500", "#800000", "#0000FF", "#3CB371", "#00BFFF"}
    local color = colors[(j % 5) + 1] 
    html_table = html_table .. "<td><font color='" .. color .. "'>" .. col .. "</font></td>"
  end
  html_table = html_table .. "</tr>"
end
html_route = html_table .. "</table>"

  luci.http.prepare_content("application/json")
  luci.http.write_json({ route = html_route })
end

function vnt_list()
 os.execute("rm -rf /tmp/vnt1-cli_list")
  local list = luci.sys.exec("$(uci -q get vnt1.@vnt-cli[0].clibin) --list 2>&1")
  list = list:gsub("Virtual Ip", "虚拟IP")
  local rows = {} 
  for line in list:gmatch("[^\r\n]+") do
    local cols = {} 
    for col in line:gmatch("%S+") do
      table.insert(cols, col)
    end
    table.insert(rows, cols) 
  end

 local html_table = "<table>"
for i, row in ipairs(rows) do
  html_table = html_table .. "<tr>"
  for j, col in ipairs(row) do
 
    local colors = {"#FFA500", "#800000", "#0000FF", "#3CB371", "#00BFFF"} 
    local color = colors[(j % 5) + 1] 
    html_table = html_table .. "<td><font color='" .. color .. "'>" .. col .. "</font></td>"
  end
  html_table = html_table .. "</tr>"
end
html_table = html_table .. "</table>"

  luci.http.prepare_content("application/json")
  luci.http.write_json({ list = html_table })
end

function vnt_cmd()
  os.execute("rm -rf /tmp/vnt1*_cmd")
  local html_cmd= luci.sys.exec("echo $(cat /proc/$(pidof vnt-cli)/cmdline | awk '{print $1}') 2>&1")
  html_cmd = html_cmd:gsub("--no", "-不")
  html_cmd = html_cmd:gsub("--dns", "dns服务")
  html_cmd = html_cmd:gsub("--ip", "--地址")
  html_cmd = html_cmd:gsub("--nic", "网卡名")
  html_cmd = html_cmd:gsub("--use", "直连")
  html_cmd = html_cmd:gsub("-channel", "方式")
  luci.http.prepare_content("application/json")
  luci.http.write_json({ cmd = html_cmd })
end
