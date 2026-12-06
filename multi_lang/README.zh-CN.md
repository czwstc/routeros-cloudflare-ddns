# RouterOS Cloudflare DDNS

[English](../README.md) | **简体中文** | [繁體中文](README.zh-TW.md) | [日本語](README.ja.md) | [हिन्दी](README.hi.md) | [Español](README.es.md) | [العربية](README.ar.md) | [Français](README.fr.md)

MikroTik RouterOS 7 的 Cloudflare DDNS 脚本。**一个脚本、一张表，就能让多个接口对应的多条 DNS 记录保持最新**，比如两条 PPPoE 线路加一个 IPv6 内网。

- 不用手工查 record ID：按域名查找记录，不存在就自动创建
- 支持 A（IPv4）和 AAAA（IPv6），同一个域名可以两种都有
- 只有 IP 变化时才调用 Cloudflare API，默认每 6 小时再强制核对一次
- API Token 单独放在路由器上的文件里，不在脚本、`/export` 或 Git 中
- 每次创建、更新、跳过、失败都写进 `CFDDNS/history.log`
- 需要 **RouterOS 7.13 或更新版本**

## 目录

- [工作原理](#how)
- [文件说明](#files)
- [第 1 步：设置 Cloudflare](#step1)
- [第 2 步：把 Token 放到路由器上](#step2)
- [第 3 步：修改脚本配置](#step3)
- [第 4 步：安装脚本](#step4)
- [第 5 步：先 dry-run 测试，再正式启用](#step5)
- [history.log 怎么看](#history)
- [排错](#troubleshooting)
- [常见问题](#faq)

<a id="how"></a>
## 工作原理

运营商给路由器的公网 IP 随时可能变化。DDNS（动态 DNS）的作用是让一个域名（比如 `home.example.com`）始终指向当前的 IP。脚本每分钟读取表里每个接口的地址，地址变了就通知 Cloudflare 更新对应的 DNS 记录。

<a id="files"></a>
## 文件说明

| 文件 | 说明 |
|---|---|
| [`cf-ddns.zh-CN.rsc`](cf-ddns.zh-CN.rsc) | 脚本（中文注释），配置在文件开头 |
| [`../cf-ddns.rsc`](../cf-ddns.rsc) | 英文注释版。各语言版本的代码完全相同，只有注释不同 |
| [`../CHANGELOG.md`](../CHANGELOG.md) | 更新记录 |

脚本在路由器上使用 `CFDDNS/` 文件夹：

| 路由器上的文件 | 内容 | 谁来创建 |
|---|---|---|
| `CFDDNS/cf-ddns.rsc` | 上传的脚本文件（安装后可删除） | 你 |
| `CFDDNS/token.txt` | Cloudflare API Token | 你 |
| `CFDDNS/history.log` | 运行历史，保留最近约 16 KB | 脚本 |

<a id="step1"></a>
## 第 1 步：设置 Cloudflare

如果你的域名已经在 Cloudflare 上，跳过 1.1 和 1.2。

### 1.1 注册账号并添加域名

1. 在 <https://dash.cloudflare.com/sign-up> 注册并验证邮箱。
2. 在控制台点击 **Add a domain**（也可能显示为 **Add site**，添加站点），输入你的域名（例如 `example.com`），继续。
3. 选择 **Free**（免费）套餐。
4. Cloudflare 会扫描你现有的 DNS 记录。检查列表后继续。

### 1.2 把域名的 NS 改到 Cloudflare

1. Cloudflare 会给出两个 nameserver，例如 `ada.ns.cloudflare.com` 和 `bob.ns.cloudflare.com`。
2. 登录你购买域名的地方（注册商，比如阿里云、腾讯云、Namecheap、GoDaddy），找到该域名的 "DNS 服务器 / Nameserver" 设置，把原来的换成 Cloudflare 给的这两个。
3. 回到 Cloudflare 点击 **Check nameservers**。生效需要几分钟到 24 小时。完成后域名状态显示 **Active**，Cloudflare 也会发邮件通知。

### 1.3 找到 Zone ID

1. 在控制台点击你的域名。
2. 在 **Overview**（概述）页面往下滚，右侧栏的 **API** 区域里有 **Zone ID**（区域 ID），点击即可复制。

Zone ID 不是机密。旁边的 Account ID（账户 ID）用不到。

### 1.4 创建 API Token

1. 点击右上角头像 → **My Profile** → **API Tokens**，或直接打开 <https://dash.cloudflare.com/profile/api-tokens>。
2. 点击 **Create Token**。
3. 在 **Edit zone DNS** 这一行点击 **Use template**。
4. **Zone Resources** 选择 `Include` → `Specific zone` → 你的域名。不要选 "All zones"：这样即使 Token 泄露，也只影响这一个域名。
5. 点击 **Continue to summary** → **Create Token**。
6. **马上复制 Token。** Cloudflare 只显示一次，丢了只能重新创建。

把 Token 当密码对待：拿到它的人可以修改这个域名的 DNS。

### 1.5 规划域名

给每个接口起一个名字，例如：

| 域名 | 类型 | 接口 |
|---|---|---|
| `wan1.home.example.com` | A | `pppoe-out1` |
| `wan2.home.example.com` | A | `pppoe-out2` |
| `v6.home.example.com` | AAAA | `bridge` |

不需要先在 Cloudflare 里建这些记录，脚本第一次正式运行时会自动创建。

<a id="step2"></a>
## 第 2 步：把 Token 放到路由器上

### token.txt 的格式

文件里**只放 Token 本身，一行**：不加引号，不加 `token=`，不放其他内容。

```
AbCdEf0123456789-example-token-not-real
```

读取时会去掉空格和换行，所以末尾有没有换行都可以。

### 方法 A：上传文件（推荐）

这样 Token 不会留在终端历史里。

1. 在电脑上新建文本文件 `token.txt`，把 Token 粘贴进去。
2. 用下面任一方式上传到路由器：
   - **WinBox 或 WebFig**：打开 **Files**，新建名为 `CFDDNS` 的文件夹（如果还没有），进入后上传 `token.txt`（WinBox 支持直接拖进去）。
   - **scp**：`scp token.txt admin@<路由器IP>:CFDDNS/token.txt`
3. 删掉电脑上的 `token.txt`。

### 方法 B：在路由器终端里输入

在 WinBox 点击 **New Terminal**，然后执行：

```
/file add name=CFDDNS type=directory
/file add name=CFDDNS/token.txt contents="你的Token"
/console clear-history
```

最后一行清掉终端历史，防止按上箭头还能看到 Token。

> 不要把 `token.txt` 提交到 Git。本仓库的 `.gitignore` 已经忽略了它。

<a id="step3"></a>
## 第 3 步：修改脚本配置

下载 [`cf-ddns.zh-CN.rsc`](cf-ddns.zh-CN.rsc)（在 GitHub 上打开文件，点击 **Download raw file**），**重命名为 `cf-ddns.rsc`**。用文本编辑器打开，只改 `===== 配置 =====` 和 `===== 配置结束 =====` 之间的部分：

```
:local zone "YOUR_ZONE_ID"
:local dir "CFDDNS"
:local ttl 120
:local dry true
:local recheckRuns 360

:local records {
  {name="wan1.home.example.com"; type="A"; iface="pppoe-out1"};
  {name="wan2.home.example.com"; type="A"; iface="pppoe-out2"};
  {name="v6.home.example.com"; type="AAAA"; iface="bridge"}
}
```

| 配置 | 含义 |
|---|---|
| `zone` | 第 1.3 步拿到的 Zone ID |
| `dir` | 路由器上的文件夹，一般不用改 |
| `ttl` | 创建或更新记录时的 TTL（秒） |
| `dry` | `true`：只把"会做什么"写进 history.log，不改 Cloudflare。第一次运行请保持 `true` |
| `recheckRuns` | 每运行多少次和 Cloudflare 强制核对一次。计时器 1 分钟时，360 = 6 小时 |

`records` 里每行是一条 DNS 记录，多一个接口就多加一行。除最后一行外，每行末尾要有 `;`。

| 字段 | 必填 | 含义 |
|---|---|---|
| `name` | 是 | 完整域名，可以用通配符，例如 `*.home.example.com` |
| `type` | 是 | `A`（IPv4）或 `AAAA`（IPv6） |
| `iface` | 是 | 从哪个接口取地址，例如 `pppoe-out1`、`bridge` |
| `private` | 否 | `true` 时允许私网/CGNAT 地址（10/8、172.16/12、192.168/16、100.64/10），默认跳过这些地址 |

**怎么看接口名：** 在 WinBox 打开 **IP → Addresses**（IPv4）或 **IPv6 → Addresses**（IPv6），**Interface** 列就是要填的名字。终端里用 `/ip address print` 或 `/ipv6 address print`。

说明：

- A 记录取接口上第一个有效 IPv4；AAAA 取第一个公网、未过期的 IPv6（跳过 `fe80::` 和 `fc00::/7`）。
- 已有记录只更新 IP 和 TTL，不会改 Cloudflare 代理（橙色云朵）开关；新建的记录默认只做 DNS 解析。
- 同一个域名、同一种类型只支持一条记录。
- 很多域名用同一个 IP：脚本只更新一条记录，其他域名在 Cloudflare 里加 **CNAME** 指向它。IP 变化时只调用一次 API。

<a id="step4"></a>
## 第 4 步：安装脚本

1. 确认 RouterOS 版本：WinBox **System → Resources**，或 `/system resource print`，必须是 7.13 或更新。
2. 把改好的 `cf-ddns.rsc` 上传到路由器的 `CFDDNS/` 文件夹（方法同第 2 步）。
3. 在终端执行：

```
/system script add name=cf-ddns policy=read,write,test,ftp source=[/file get CFDDNS/cf-ddns.rsc contents]
```

以后更新脚本：上传新文件，然后执行：

```
/system script set cf-ddns source=[/file get CFDDNS/cf-ddns.rsc contents]
```

不想上传文件也可以：WinBox 打开 **System → Scripts**，点 **+**，名字填 `cf-ddns`，勾选 **read**、**write**、**test**、**ftp**，把整个文件内容粘贴到 **Source**，点 **OK**。

<a id="step5"></a>
## 第 5 步：先 dry-run 测试，再正式启用

保持 `dry=true` 运行一次：

```
/system script run cf-ddns
/file print detail where name="CFDDNS/history.log"
```

如果运行命令输出了 `syntax error` 或其他错误，说明脚本没有执行，请看[排错](#troubleshooting)。

history.log 里应该出现类似的行：

```
2026-12-06 18:40:01 DRY A wan1.home.example.com: would create, (none) -> 203.0.113.10 (pppoe-out1)
2026-12-06 18:40:02 DRY AAAA v6.home.example.com: would update 0123abcd..., 2001:db8::1 -> 2001:db8::2 (bridge)
2026-12-06 18:40:02 SKIP A wan2.home.example.com: no usable address on pppoe-out2
```

确认域名和 IP 都正确后：

1. 把 `:local dry true` 改成 `:local dry false`，更新脚本（第 4 步）。
2. 运行一次 `/system script run cf-ddns`。history.log 里会出现 `CREATE` 或 `UPDATE`，Cloudflare 的 **DNS → Records** 里也能看到记录。
3. 添加计时器，每分钟运行一次：

```
/system scheduler add name=cf-ddns interval=1m on-event="/system script run cf-ddns" policy=read,write,test,ftp
```

<a id="history"></a>
## history.log 怎么看

每行格式：`日期 时间 动作 类型 域名: 详情`

| 动作 | 含义 |
|---|---|
| `CREATE` | 记录不存在，已创建 |
| `UPDATE` | IP 变了，已更新 |
| `SKIP` | 接口上没有可用地址（每次开始出现时记一次） |
| `FAIL` | API 调用或其他错误，下次运行重试 |
| `DRY` | dry-run 模式下"会做什么" |

<a id="troubleshooting"></a>
## 排错

| 现象 | 检查什么 |
|---|---|
| 运行后 history.log 没有内容 | 在终端执行 `/system script run cf-ddns`，看输出的错误。确认 RouterOS 是 7.13+ |
| `token file CFDDNS/token.txt not found` | 文件名和文件夹名区分大小写，用 `/file print` 检查 |
| `lookup failed` 或 `status 400/403` | Token 错误、过期，或没有这个域名的编辑权限。也检查一下 Zone ID |
| `SKIP ... no usable address` | 接口名写错、接口没有连上，或（A 记录）地址是私网/CGNAT |
| `previous run still active` | 之前某次运行被中断，连续跳过 5 次后会自动解锁 |
| 粘贴后注释变成乱码 | 改用英文版 `cf-ddns.rsc`，各语言版本代码相同 |

更多：

- 失败也会写进系统日志：`/log print where message~"cf-ddns"`
- 查看每条记录上次推送的 IP：`:global CfDdnsCache; :put $CfDdnsCache`
- 下次运行强制全部重新核对：`:global CfDdnsCache; :set CfDdnsCache`

<a id="faq"></a>
## 常见问题

**Cloudflare 免费套餐够用吗？** 够用。

**能配合通配符证书吗？** DNS 通配符必须是完整的一段（`*.home.example.com`），`*-wan.home.example.com` 这种写法无效。像 `a-wan.home.example.com` 这样的名字，可以建 CNAME 指向脚本更新的记录，`*.home.example.com` 的证书能覆盖它们。

**IPv6 前缀会变也能用吗？** 能。把 AAAA 记录指向持有该前缀地址的接口（通常是 `bridge`）。

**Token 会出现在导出或备份里吗？** 不会出现在 `/export` 里。但它是路由器上的普通文件，能复制路由器文件的人（WinBox **Files**、scp）都能读到，所以要管好路由器的登录权限。

## 许可证

MIT
