# RouterOS Cloudflare DDNS

[English](../README.md) | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-TW.md) | **日本語** | [हिन्दी](README.hi.md) | [Español](README.es.md) | [العربية](README.ar.md) | [Français](README.fr.md)

MikroTik RouterOS 7 用の Cloudflare DDNS スクリプトです。**1 つのスクリプトと 1 つの表で、複数のインターフェースに対応する複数の DNS レコードを最新に保ちます**。たとえば PPPoE 回線 2 本と IPv6 の LAN を同時に扱えます。

- レコード ID を調べる必要はありません。名前でレコードを探し、なければ自動で作成します
- A（IPv4）と AAAA（IPv6）に対応。同じ名前に両方を設定できます
- IP が変わったときだけ Cloudflare API を呼び出し、既定で 6 時間ごとに強制照合します
- API トークンはルーター上の別ファイルに保存し、スクリプト・`/export`・Git には含まれません
- 作成・更新・スキップ・失敗はすべて `CFDDNS/history.log` に記録されます
- **RouterOS 7.13 以降**が必要です

## 目次

- [仕組み](#how)
- [ファイル](#files)
- [ステップ 1：Cloudflare の設定](#step1)
- [ステップ 2：トークンをルーターに置く](#step2)
- [ステップ 3：スクリプトの設定を編集](#step3)
- [ステップ 4：スクリプトのインストール](#step4)
- [ステップ 5：dry-run で確認してから本番運用](#step5)
- [history.log の見方](#history)
- [トラブルシューティング](#troubleshooting)
- [よくある質問](#faq)

<a id="how"></a>
## 仕組み

プロバイダーがルーターに割り当てるグローバル IP は、いつ変わってもおかしくありません。DDNS（ダイナミック DNS）は、`home.example.com` のようなドメイン名が常に現在の IP を指すようにする仕組みです。スクリプトは毎分、表に書かれた各インターフェースのアドレスを読み、変わっていれば Cloudflare に対応する DNS レコードの更新を依頼します。

<a id="files"></a>
## ファイル

| ファイル | 内容 |
|---|---|
| [`cf-ddns.ja.rsc`](cf-ddns.ja.rsc) | スクリプト（日本語コメント）。設定はファイルの先頭にあります |
| [`../cf-ddns.rsc`](../cf-ddns.rsc) | 英語コメント版。どの言語版もコードは同じで、コメントだけが異なります |
| [`../CHANGELOG.md`](../CHANGELOG.md) | 変更履歴 |

ルーター上では `CFDDNS/` フォルダーを使います：

| ルーター上のファイル | 内容 | 作成者 |
|---|---|---|
| `CFDDNS/cf-ddns.rsc` | アップロードしたスクリプトファイル（インストール後は削除可） | あなた |
| `CFDDNS/token.txt` | Cloudflare API トークン | あなた |
| `CFDDNS/history.log` | 実行履歴（直近約 16 KB） | スクリプト |

<a id="step1"></a>
## ステップ 1：Cloudflare の設定

ドメインがすでに Cloudflare にある場合は、1.1 と 1.2 を飛ばしてください。

### 1.1 アカウント作成とドメイン追加

1. <https://dash.cloudflare.com/sign-up> で登録し、メールアドレスを確認します。
2. ダッシュボードで **Add a domain**（**Add site** と表示される場合もあります）をクリックし、ドメイン（例：`example.com`）を入力して進みます。
3. **Free** プランを選びます。
4. Cloudflare が既存の DNS レコードを読み込みます。一覧を確認して進みます。

### 1.2 ネームサーバーを Cloudflare に変更

1. Cloudflare が 2 つのネームサーバーを表示します（例：`ada.ns.cloudflare.com` と `bob.ns.cloudflare.com`）。
2. ドメインを購入したサービス（レジストラ。お名前.com、ムームードメイン、Namecheap など）にログインし、ドメインのネームサーバー設定を Cloudflare の 2 つに置き換えます。
3. Cloudflare に戻り **Check nameservers** をクリックします。反映には数分から 24 時間かかります。完了するとドメインが **Active** になり、Cloudflare からメールが届きます。

### 1.3 Zone ID を確認

1. ダッシュボードでドメインをクリックします。
2. **Overview**（概要）ページを下にスクロールすると、右側の **API** 欄に **Zone ID** があります。クリックでコピーできます。

Zone ID は秘密情報ではありません。隣の Account ID は使いません。

### 1.4 API トークンを作成

1. 右上のアイコン → **My Profile** → **API Tokens**、または <https://dash.cloudflare.com/profile/api-tokens> を開きます。
2. **Create Token** をクリックします。
3. **Edit zone DNS** の行で **Use template** をクリックします。
4. **Zone Resources** で `Include` → `Specific zone` → 自分のドメインを選びます。"All zones" は選ばないでください。トークンが漏れても、影響をこのドメインだけに抑えられます。
5. **Continue to summary** → **Create Token** をクリックします。
6. **トークンをすぐにコピーしてください。** 表示されるのは一度だけです。紛失したら作り直します。

トークンはパスワードと同じように扱ってください。持っている人は誰でもこのドメインの DNS を変更できます。

### 1.5 DNS 名を決める

インターフェースごとに名前を決めます。例：

| 名前 | タイプ | インターフェース |
|---|---|---|
| `wan1.home.example.com` | A | `pppoe-out1` |
| `wan2.home.example.com` | A | `pppoe-out2` |
| `v6.home.example.com` | AAAA | `bridge` |

Cloudflare でこれらのレコードを事前に作る必要はありません。スクリプトの最初の本番実行で作成されます。

<a id="step2"></a>
## ステップ 2：トークンをルーターに置く

### token.txt の形式

ファイルには**トークンだけを 1 行**で書きます。引用符や `token=` などは付けません。

```
AbCdEf0123456789-example-token-not-real
```

読み込み時に空白と改行は取り除かれるので、末尾の改行はあってもなくても構いません。

### 方法 A：ファイルをアップロード（おすすめ）

この方法ならトークンがターミナルの履歴に残りません。

1. パソコンで `token.txt` というテキストファイルを作り、トークンを貼り付けます。
2. 次のどちらかでルーターにアップロードします：
   - **WinBox または WebFig**：**Files** を開き、`CFDDNS` フォルダーを作成（なければ）、その中に `token.txt` をアップロードします（WinBox ではドラッグ＆ドロップできます）。
   - **scp**：`scp token.txt admin@<ルーターの IP>:CFDDNS/token.txt`
3. パソコン上の `token.txt` を削除します。

### 方法 B：ルーターのターミナルで入力

WinBox で **New Terminal** を開き、次を実行します：

```
/file add name=CFDDNS type=directory
/file add name=CFDDNS/token.txt contents="あなたのトークン"
/console clear-history
```

最後の行でターミナル履歴を消去し、上矢印キーでトークンが出てこないようにします。

> `token.txt` は Git にコミットしないでください。このリポジトリの `.gitignore` で除外済みです。

<a id="step3"></a>
## ステップ 3：スクリプトの設定を編集

[`cf-ddns.ja.rsc`](cf-ddns.ja.rsc) をダウンロードし（GitHub でファイルを開き **Download raw file** をクリック）、**`cf-ddns.rsc` に名前を変更**します。テキストエディターで開き、`===== 設定 =====` と `===== 設定ここまで =====` の間だけを変更します：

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

| 設定 | 意味 |
|---|---|
| `zone` | ステップ 1.3 の Zone ID |
| `dir` | ルーター上のフォルダー。通常は変更不要 |
| `ttl` | 作成・更新するレコードの TTL（秒） |
| `dry` | `true`：何をするかを history.log に書くだけで、Cloudflare は変更しません。初回は `true` のままにしてください |
| `recheckRuns` | この回数ごとに Cloudflare と強制照合します。スケジューラーが 1 分間隔なら 360 = 6 時間 |

`records` の 1 行が 1 つの DNS レコードです。インターフェースを増やすときは行を追加します。最後の行以外は末尾に `;` が必要です。

| 項目 | 必須 | 意味 |
|---|---|---|
| `name` | はい | 完全なドメイン名。ワイルドカードも可（例：`*.home.example.com`） |
| `type` | はい | `A`（IPv4）または `AAAA`（IPv6） |
| `iface` | はい | アドレスを読むインターフェース（例：`pppoe-out1`、`bridge`） |
| `private` | いいえ | `true` でプライベート/CGNAT アドレス（10/8、172.16/12、192.168/16、100.64/10）を許可。既定ではスキップします |

**インターフェース名の調べ方：** WinBox で **IP → Addresses**（IPv4）または **IPv6 → Addresses**（IPv6）を開くと、**Interface** 列に使う名前が表示されます。ターミナルでは `/ip address print` または `/ipv6 address print`。

補足：

- A レコードはインターフェース上の最初の有効な IPv4 を使います。AAAA は最初のグローバルで有効期限内の IPv6 を使います（`fe80::` と `fc00::/7` は除外）。
- 既存レコードは IP と TTL だけを更新し、Cloudflare のプロキシ（オレンジの雲）設定は変更しません。新規レコードは DNS のみで作成します。
- 同じ名前・同じタイプのレコードは 1 つだけです。
- 多くの名前を同じ IP に向けたい場合：スクリプトでは 1 つのレコードだけを更新し、他の名前は Cloudflare で **CNAME** としてそのレコードに向けます。IP が変わっても API 呼び出しは 1 回で済みます。

<a id="step4"></a>
## ステップ 4：スクリプトのインストール

1. RouterOS のバージョンを確認します：WinBox の **System → Resources**、または `/system resource print`。7.13 以降が必要です。
2. 編集した `cf-ddns.rsc` をルーターの `CFDDNS/` フォルダーにアップロードします（ステップ 2 と同じ方法）。
3. ターミナルで実行します：

```
/system script add name=cf-ddns policy=read,write,test,ftp source=[/file get CFDDNS/cf-ddns.rsc contents]
```

後でスクリプトを更新するときは、新しいファイルをアップロードしてから実行します：

```
/system script set cf-ddns source=[/file get CFDDNS/cf-ddns.rsc contents]
```

アップロードしない方法：WinBox で **System → Scripts** を開き、**+** をクリック、名前を `cf-ddns` にし、**read**、**write**、**test**、**ftp** にチェックを入れ、ファイルの内容をすべて **Source** に貼り付けて **OK** をクリックします。

<a id="step5"></a>
## ステップ 5：dry-run で確認してから本番運用

`dry=true` のまま 1 回実行します：

```
/system script run cf-ddns
/file print detail where name="CFDDNS/history.log"
```

実行コマンドが `syntax error` などのエラーを表示した場合、スクリプトは実行されていません。[トラブルシューティング](#troubleshooting)を参照してください。

history.log には次のような行が出るはずです：

```
2026-12-06 18:40:01 DRY A wan1.home.example.com: would create, (none) -> 203.0.113.10 (pppoe-out1)
2026-12-06 18:40:02 DRY AAAA v6.home.example.com: would update 0123abcd..., 2001:db8::1 -> 2001:db8::2 (bridge)
2026-12-06 18:40:02 SKIP A wan2.home.example.com: no usable address on pppoe-out2
```

名前と IP が正しければ：

1. `:local dry true` を `:local dry false` に変え、スクリプトを更新します（ステップ 4）。
2. `/system script run cf-ddns` を 1 回実行します。history.log に `CREATE` または `UPDATE` が出て、Cloudflare の **DNS → Records** にもレコードが表示されます。
3. 毎分実行するスケジューラーを追加します：

```
/system scheduler add name=cf-ddns interval=1m on-event="/system script run cf-ddns" policy=read,write,test,ftp
```

<a id="history"></a>
## history.log の見方

各行の形式：`日付 時刻 動作 タイプ 名前: 詳細`

| 動作 | 意味 |
|---|---|
| `CREATE` | レコードがなかったので作成した |
| `UPDATE` | IP が変わったので更新した |
| `SKIP` | インターフェースに使えるアドレスがない（発生し始めたときに 1 回記録） |
| `FAIL` | API 呼び出しなどのエラー。次回再試行します |
| `DRY` | dry-run モードでの「実行予定」 |

<a id="troubleshooting"></a>
## トラブルシューティング

| 症状 | 確認すること |
|---|---|
| 実行しても history.log に何も出ない | ターミナルで `/system script run cf-ddns` を実行し、表示されるエラーを確認。RouterOS が 7.13 以降か確認 |
| `token file CFDDNS/token.txt not found` | ファイル名とフォルダー名は大文字小文字を区別します。`/file print` で確認 |
| `lookup failed` または `status 400/403` | トークンが違う・期限切れ・このゾーンの編集権限がない。Zone ID も確認 |
| `SKIP ... no usable address` | インターフェース名の誤り、回線が切れている、または（A レコードで）アドレスがプライベート/CGNAT |
| `previous run still active` | 以前の実行が中断されました。5 回スキップ後にロックは自動解除されます |
| 貼り付けるとコメントが文字化けする | 英語版の `cf-ddns.rsc` を使ってください。コードはどの言語版も同じです |

その他：

- 失敗はシステムログにも出ます：`/log print where message~"cf-ddns"`
- 各レコードに最後に送った IP：`:global CfDdnsCache; :put $CfDdnsCache`
- 次回の実行で全件を強制照合：`:global CfDdnsCache; :set CfDdnsCache`

<a id="faq"></a>
## よくある質問

**Cloudflare の無料プランで足りますか？** はい。

**ワイルドカード証明書と組み合わせられますか？** DNS のワイルドカードは 1 つのラベル全体である必要があります（`*.home.example.com`）。`*-wan.home.example.com` は無効です。`a-wan.home.example.com` のような名前は、スクリプトが更新するレコードへの CNAME にすれば、`*.home.example.com` の証明書でカバーできます。

**IPv6 プレフィックスが変わっても使えますか？** はい。プレフィックスのアドレスを持つインターフェース（多くは `bridge`）を AAAA レコードに指定します。

**トークンはエクスポートやバックアップに含まれますか？** `/export` には含まれません。ただしルーター上の通常のファイルなので、ルーターのファイルをコピーできる人（WinBox の **Files**、scp）は読めます。ルーターへのアクセスは厳重に管理してください。

## ライセンス

MIT
