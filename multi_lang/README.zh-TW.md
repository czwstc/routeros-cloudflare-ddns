# RouterOS Cloudflare DDNS

[English](../README.md) | [简体中文](README.zh-CN.md) | **繁體中文** | [日本語](README.ja.md) | [हिन्दी](README.hi.md) | [Español](README.es.md) | [العربية](README.ar.md) | [Français](README.fr.md)

MikroTik RouterOS 7 的 Cloudflare DDNS 腳本。**一個腳本、一張表，就能讓多個介面對應的多筆 DNS 記錄保持最新**，例如兩條 PPPoE 線路加上一個 IPv6 內網。

- 不必手動查 record ID：依網域名稱查找記錄，不存在就自動建立
- 支援 A（IPv4）和 AAAA（IPv6），同一個名稱可以兩種都有
- 只有 IP 變動時才呼叫 Cloudflare API，預設每 6 小時再強制核對一次
- API Token 單獨存放在路由器上的檔案，不會出現在腳本、`/export` 或 Git 中
- 每次建立、更新、略過、失敗都會寫進 `CFDDNS/history.log`
- 需要 **RouterOS 7.13 或更新版本**

## 目錄

- [運作原理](#how)
- [檔案說明](#files)
- [第 1 步：設定 Cloudflare](#step1)
- [第 2 步：把 Token 放到路由器上](#step2)
- [第 3 步：修改腳本設定](#step3)
- [第 4 步：安裝腳本](#step4)
- [第 5 步：先 dry-run 測試，再正式啟用](#step5)
- [如何閱讀 history.log](#history)
- [疑難排解](#troubleshooting)
- [常見問題](#faq)

<a id="how"></a>
## 運作原理

ISP 配給路由器的公網 IP 隨時可能改變。DDNS（動態 DNS）的作用是讓一個網域名稱（例如 `home.example.com`）始終指向目前的 IP。腳本每分鐘讀取表中每個介面的位址，位址一變就通知 Cloudflare 更新對應的 DNS 記錄。

<a id="files"></a>
## 檔案說明

| 檔案 | 說明 |
|---|---|
| [`cf-ddns.zh-TW.rsc`](cf-ddns.zh-TW.rsc) | 腳本（繁體中文註解），設定在檔案開頭 |
| [`../cf-ddns.rsc`](../cf-ddns.rsc) | 英文註解版。各語言版本的程式碼完全相同，只有註解不同 |
| [`../CHANGELOG.md`](../CHANGELOG.md) | 更新紀錄 |

腳本在路由器上使用 `CFDDNS/` 資料夾：

| 路由器上的檔案 | 內容 | 由誰建立 |
|---|---|---|
| `CFDDNS/cf-ddns.rsc` | 上傳的腳本檔（安裝後可刪除） | 你 |
| `CFDDNS/token.txt` | Cloudflare API Token | 你 |
| `CFDDNS/history.log` | 執行紀錄，保留最近約 16 KB | 腳本 |

<a id="step1"></a>
## 第 1 步：設定 Cloudflare

如果你的網域已經在 Cloudflare 上，請略過 1.1 和 1.2。

### 1.1 註冊帳號並新增網域

1. 在 <https://dash.cloudflare.com/sign-up> 註冊並驗證電子郵件。
2. 在儀表板點選 **Add a domain**（也可能顯示為 **Add site**），輸入你的網域（例如 `example.com`），繼續。
3. 選擇 **Free**（免費）方案。
4. Cloudflare 會掃描你現有的 DNS 記錄。確認清單後繼續。

### 1.2 把網域的名稱伺服器改到 Cloudflare

1. Cloudflare 會提供兩個名稱伺服器，例如 `ada.ns.cloudflare.com` 和 `bob.ns.cloudflare.com`。
2. 登入你購買網域的地方（註冊商，例如 GoDaddy、Namecheap、PChome、Gandi），找到該網域的「名稱伺服器 / Nameserver」設定，把原本的換成 Cloudflare 提供的這兩個。
3. 回到 Cloudflare 點選 **Check nameservers**。生效需要幾分鐘到 24 小時。完成後網域狀態會顯示 **Active**，Cloudflare 也會寄信通知。

### 1.3 找到 Zone ID

1. 在儀表板點選你的網域。
2. 在 **Overview**（概觀）頁面往下捲動，右側欄的 **API** 區塊中有 **Zone ID**（區域 ID），點一下即可複製。

Zone ID 不是機密。旁邊的 Account ID（帳戶 ID）用不到。

### 1.4 建立 API Token

1. 點右上角頭像 → **My Profile** → **API Tokens**，或直接開啟 <https://dash.cloudflare.com/profile/api-tokens>。
2. 點選 **Create Token**。
3. 在 **Edit zone DNS** 這一列點選 **Use template**。
4. **Zone Resources** 選擇 `Include` → `Specific zone` → 你的網域。不要選 "All zones"：這樣即使 Token 外洩，也只影響這一個網域。
5. 點選 **Continue to summary** → **Create Token**。
6. **立刻複製 Token。** Cloudflare 只會顯示一次，遺失就只能重新建立。

請把 Token 當成密碼保管：拿到它的人可以修改這個網域的 DNS。

### 1.5 規劃網域名稱

為每個介面取一個名稱，例如：

| 名稱 | 類型 | 介面 |
|---|---|---|
| `wan1.home.example.com` | A | `pppoe-out1` |
| `wan2.home.example.com` | A | `pppoe-out2` |
| `v6.home.example.com` | AAAA | `bridge` |

不需要先在 Cloudflare 建立這些記錄，腳本第一次正式執行時會自動建立。

<a id="step2"></a>
## 第 2 步：把 Token 放到路由器上

### token.txt 的格式

檔案中**只放 Token 本身，一行**：不加引號、不加 `token=`、不放其他內容。

```
AbCdEf0123456789-example-token-not-real
```

讀取時會去掉空白和換行，所以結尾有沒有換行都沒關係。

### 方法 A：上傳檔案（建議）

這樣 Token 不會留在終端機歷史紀錄裡。

1. 在電腦上建立文字檔 `token.txt`，把 Token 貼進去。
2. 用以下任一方式上傳到路由器：
   - **WinBox 或 WebFig**：開啟 **Files**，建立名為 `CFDDNS` 的資料夾（如果還沒有），進入後上傳 `token.txt`（WinBox 可以直接拖曳）。
   - **scp**：`scp token.txt admin@<路由器IP>:CFDDNS/token.txt`
3. 刪除電腦上的 `token.txt`。

### 方法 B：在路由器終端機輸入

在 WinBox 點選 **New Terminal**，然後執行：

```
/file add name=CFDDNS type=directory
/file add name=CFDDNS/token.txt contents="你的Token"
/console clear-history
```

最後一行清除終端機歷史，避免按上方向鍵還能看到 Token。

> 不要把 `token.txt` 提交到 Git。本儲存庫的 `.gitignore` 已經忽略它。

<a id="step3"></a>
## 第 3 步：修改腳本設定

下載 [`cf-ddns.zh-TW.rsc`](cf-ddns.zh-TW.rsc)（在 GitHub 開啟檔案，點選 **Download raw file**），**重新命名為 `cf-ddns.rsc`**。用文字編輯器開啟，只修改 `===== 設定 =====` 和 `===== 設定結束 =====` 之間的部分：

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

| 設定 | 意義 |
|---|---|
| `zone` | 第 1.3 步取得的 Zone ID |
| `dir` | 路由器上的資料夾，通常不用改 |
| `ttl` | 建立或更新記錄時的 TTL（秒） |
| `dry` | `true`：只把「會做什麼」寫進 history.log，不修改 Cloudflare。第一次執行請保持 `true` |
| `recheckRuns` | 每執行幾次就和 Cloudflare 強制核對一次。排程每 1 分鐘時，360 = 6 小時 |

`records` 中每一行是一筆 DNS 記錄，多一個介面就多加一行。除了最後一行，每行結尾都要有 `;`。

| 欄位 | 必填 | 意義 |
|---|---|---|
| `name` | 是 | 完整網域名稱，可用萬用字元，例如 `*.home.example.com` |
| `type` | 是 | `A`（IPv4）或 `AAAA`（IPv6） |
| `iface` | 是 | 從哪個介面取位址，例如 `pppoe-out1`、`bridge` |
| `private` | 否 | `true` 時允許私有/CGNAT 位址（10/8、172.16/12、192.168/16、100.64/10），預設會略過 |

**如何查介面名稱：** 在 WinBox 開啟 **IP → Addresses**（IPv4）或 **IPv6 → Addresses**（IPv6），**Interface** 欄就是要填的名稱。終端機可用 `/ip address print` 或 `/ipv6 address print`。

說明：

- A 記錄取介面上第一個有效 IPv4；AAAA 取第一個公網、未過期的 IPv6（略過 `fe80::` 和 `fc00::/7`）。
- 已存在的記錄只更新 IP 和 TTL，不會更改 Cloudflare 代理（橘色雲朵）設定；新建立的記錄預設只做 DNS 解析。
- 同一個名稱、同一種類型只支援一筆記錄。
- 多個名稱使用同一個 IP：腳本只更新一筆記錄，其他名稱在 Cloudflare 新增 **CNAME** 指向它。IP 變動時只需呼叫一次 API。

<a id="step4"></a>
## 第 4 步：安裝腳本

1. 確認 RouterOS 版本：WinBox **System → Resources**，或 `/system resource print`，必須是 7.13 或更新。
2. 把改好的 `cf-ddns.rsc` 上傳到路由器的 `CFDDNS/` 資料夾（方法同第 2 步）。
3. 在終端機執行：

```
/system script add name=cf-ddns policy=read,write,test,ftp source=[/file get CFDDNS/cf-ddns.rsc contents]
```

之後要更新腳本：上傳新檔案，然後執行：

```
/system script set cf-ddns source=[/file get CFDDNS/cf-ddns.rsc contents]
```

不想上傳檔案也可以：WinBox 開啟 **System → Scripts**，點 **+**，名稱填 `cf-ddns`，勾選 **read**、**write**、**test**、**ftp**，把整個檔案內容貼到 **Source**，點 **OK**。

<a id="step5"></a>
## 第 5 步：先 dry-run 測試，再正式啟用

保持 `dry=true` 執行一次：

```
/system script run cf-ddns
/file print detail where name="CFDDNS/history.log"
```

如果執行指令輸出 `syntax error` 或其他錯誤，代表腳本沒有執行，請參考[疑難排解](#troubleshooting)。

history.log 中應該會出現類似這樣的行：

```
2026-12-06 18:40:01 DRY A wan1.home.example.com: would create, (none) -> 203.0.113.10 (pppoe-out1)
2026-12-06 18:40:02 DRY AAAA v6.home.example.com: would update 0123abcd..., 2001:db8::1 -> 2001:db8::2 (bridge)
2026-12-06 18:40:02 SKIP A wan2.home.example.com: no usable address on pppoe-out2
```

確認名稱和 IP 都正確後：

1. 把 `:local dry true` 改成 `:local dry false`，更新腳本（第 4 步）。
2. 執行一次 `/system script run cf-ddns`。history.log 會出現 `CREATE` 或 `UPDATE`，Cloudflare 的 **DNS → Records** 也看得到記錄。
3. 新增排程，每分鐘執行一次：

```
/system scheduler add name=cf-ddns interval=1m on-event="/system script run cf-ddns" policy=read,write,test,ftp
```

<a id="history"></a>
## 如何閱讀 history.log

每行格式：`日期 時間 動作 類型 名稱: 詳情`

| 動作 | 意義 |
|---|---|
| `CREATE` | 記錄不存在，已建立 |
| `UPDATE` | IP 變動，已更新 |
| `SKIP` | 介面上沒有可用位址（每次開始發生時記錄一次） |
| `FAIL` | API 呼叫或其他錯誤，下次執行重試 |
| `DRY` | dry-run 模式下「會做什麼」 |

<a id="troubleshooting"></a>
## 疑難排解

| 現象 | 檢查項目 |
|---|---|
| 執行後 history.log 沒有內容 | 在終端機執行 `/system script run cf-ddns`，查看輸出的錯誤。確認 RouterOS 是 7.13+ |
| `token file CFDDNS/token.txt not found` | 檔名和資料夾名稱區分大小寫，用 `/file print` 檢查 |
| `lookup failed` 或 `status 400/403` | Token 錯誤、過期，或沒有這個網域的編輯權限。也請檢查 Zone ID |
| `SKIP ... no usable address` | 介面名稱寫錯、介面未連線，或（A 記錄）位址是私有/CGNAT |
| `previous run still active` | 先前某次執行被中斷，連續略過 5 次後會自動解鎖 |
| 貼上後註解變成亂碼 | 改用英文版 `cf-ddns.rsc`，各語言版本程式碼相同 |

更多：

- 失敗也會寫進系統日誌：`/log print where message~"cf-ddns"`
- 查看每筆記錄上次推送的 IP：`:global CfDdnsCache; :put $CfDdnsCache`
- 下次執行時強制全部重新核對：`:global CfDdnsCache; :set CfDdnsCache`

<a id="faq"></a>
## 常見問題

**Cloudflare 免費方案夠用嗎？** 夠用。

**可以搭配萬用字元憑證嗎？** DNS 萬用字元必須是完整的一段（`*.home.example.com`），`*-wan.home.example.com` 這種寫法無效。像 `a-wan.home.example.com` 這類名稱，可以建立 CNAME 指向腳本更新的記錄，`*.home.example.com` 的憑證就能涵蓋它們。

**IPv6 前綴會變動也能用嗎？** 可以。把 AAAA 記錄指向持有該前綴位址的介面（通常是 `bridge`）。

**Token 會出現在匯出或備份中嗎？** 不會出現在 `/export` 中。但它是路由器上的一般檔案，能複製路由器檔案的人（WinBox **Files**、scp）都讀得到，所以請管好路由器的登入權限。

## 授權

MIT
