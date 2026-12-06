# RouterOS Cloudflare DDNS

**English** | [简体中文](multi_lang/README.zh-CN.md) | [繁體中文](multi_lang/README.zh-TW.md) | [日本語](multi_lang/README.ja.md) | [हिन्दी](multi_lang/README.hi.md) | [Español](multi_lang/README.es.md) | [العربية](multi_lang/README.ar.md) | [Français](multi_lang/README.fr.md)

A Cloudflare DDNS script for MikroTik RouterOS 7. **One script and one table keep many DNS records in sync with many interfaces**, such as two PPPoE lines and an IPv6 LAN.

- No record IDs to look up: records are found by name, and created if they do not exist
- A (IPv4) and AAAA (IPv6) records; one name can have both
- Calls the Cloudflare API only when an IP changes, and re-checks every 6 hours by default
- The API token sits in its own file on the router, never in the script, `/export` or Git
- Every create, update, skip and failure is written to `CFDDNS/history.log`
- Needs **RouterOS 7.13 or newer**

## Contents

- [How it works](#how-it-works)
- [Files](#files)
- [Step 1: Set up Cloudflare](#step-1-set-up-cloudflare)
- [Step 2: Put the token on the router](#step-2-put-the-token-on-the-router)
- [Step 3: Edit the script settings](#step-3-edit-the-script-settings)
- [Step 4: Install the script](#step-4-install-the-script)
- [Step 5: Test with a dry run, then go live](#step-5-test-with-a-dry-run-then-go-live)
- [Reading history.log](#reading-historylog)
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)

## How it works

Your ISP gives your router a public IP that can change at any time. DDNS (dynamic DNS) keeps a domain name, such as `home.example.com`, pointing at the current IP. Every minute the script reads the address of each interface in its table. When an address changes, it asks Cloudflare to update the matching DNS record.

## Files

| File | What it is |
|---|---|
| [`cf-ddns.rsc`](cf-ddns.rsc) | The script, with English comments. Settings are at the top |
| [`multi_lang/`](multi_lang/) | This guide and the script in other languages. The code is identical; only the comments are translated |
| [`CHANGELOG.md`](CHANGELOG.md) | Change history |

On the router, the script uses a folder named `CFDDNS/`:

| File on the router | Contents | Created by |
|---|---|---|
| `CFDDNS/cf-ddns.rsc` | The uploaded script file (can be deleted after install) | You |
| `CFDDNS/token.txt` | Your Cloudflare API token | You |
| `CFDDNS/history.log` | Run history, last ~16 KB | The script |

## Step 1: Set up Cloudflare

Skip 1.1 and 1.2 if your domain is already on Cloudflare.

### 1.1 Create an account and add your domain

1. Sign up at <https://dash.cloudflare.com/sign-up> and verify your email.
2. On the dashboard, click **Add a domain** (also shown as **Add site**), type your domain (for example `example.com`) and continue.
3. Choose the **Free** plan.
4. Cloudflare scans your existing DNS records. Check the list and continue.

### 1.2 Point your domain at Cloudflare's nameservers

1. Cloudflare shows two nameservers, such as `ada.ns.cloudflare.com` and `bob.ns.cloudflare.com`.
2. Log in where you bought the domain (your registrar, such as Namecheap, GoDaddy or Alibaba Cloud). Find the nameserver (DNS server) setting for the domain and replace the existing nameservers with the two from Cloudflare.
3. Back in Cloudflare, click **Check nameservers**. It can take a few minutes to 24 hours. When it is done, the domain shows **Active** and Cloudflare sends you an email.

### 1.3 Find your Zone ID

1. In the dashboard, click your domain.
2. On the **Overview** page, scroll down. The right-hand column has an **API** section with the **Zone ID**. Click to copy it.

The Zone ID is not a secret. You do not need the Account ID shown next to it.

### 1.4 Create an API token

1. Click your profile icon (top right) → **My Profile** → **API Tokens**, or open <https://dash.cloudflare.com/profile/api-tokens>.
2. Click **Create Token**.
3. Next to **Edit zone DNS**, click **Use template**.
4. Under **Zone Resources**, choose `Include` → `Specific zone` → your domain. Do not choose "All zones": if the token leaks, only this domain is affected.
5. Click **Continue to summary** → **Create Token**.
6. **Copy the token now.** Cloudflare shows it only once. If you lose it, create a new one.

Treat the token like a password. Anyone who has it can change this domain's DNS.

### 1.5 Decide on your DNS names

Pick a name for each interface, for example:

| Name | Type | Interface |
|---|---|---|
| `wan1.home.example.com` | A | `pppoe-out1` |
| `wan2.home.example.com` | A | `pppoe-out2` |
| `v6.home.example.com` | AAAA | `bridge` |

You do not have to create these records in Cloudflare. The script creates them on its first real run.

## Step 2: Put the token on the router

### Format of token.txt

The file holds **only the token, on one line**: no quotes, no `token=`, nothing else.

```
AbCdEf0123456789-example-token-not-real
```

Spaces and line breaks are removed when the file is read, so a trailing newline is fine.

### Method A: upload the file (recommended)

The token does not end up in the terminal history this way.

1. On your computer, create a text file named `token.txt` and paste the token into it.
2. Upload it to the router, using either:
   - **WinBox or WebFig**: open **Files**, create a folder named `CFDDNS` (if it does not exist), open it and upload `token.txt` (drag and drop works in WinBox).
   - **scp**: `scp token.txt admin@<router IP>:CFDDNS/token.txt`
3. Delete `token.txt` from your computer.

### Method B: type it in the router terminal

In WinBox, click **New Terminal**, then run:

```
/file add name=CFDDNS type=directory
/file add name=CFDDNS/token.txt contents="YOUR_TOKEN"
/console clear-history
```

The last line clears the terminal history so the token cannot be recalled with the up arrow.

> Never commit `token.txt` to Git. This repository's `.gitignore` already ignores it.

## Step 3: Edit the script settings

Download [`cf-ddns.rsc`](cf-ddns.rsc) (on GitHub, open the file and click **Download raw file**). Open it in a text editor and change only the block between `===== Settings =====` and `===== End of settings =====`:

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

| Setting | Meaning |
|---|---|
| `zone` | Your Zone ID from step 1.3 |
| `dir` | The folder on the router. Usually leave it as is |
| `ttl` | TTL in seconds for created or updated records |
| `dry` | `true`: only write what would happen to history.log, never change Cloudflare. Keep `true` for the first run |
| `recheckRuns` | Re-check against Cloudflare every this many runs. With a 1-minute scheduler, 360 = 6 hours |

Each line in `records` is one DNS record. To add an interface, add a line. Every line ends with `;` except the last one.

| Field | Required | Meaning |
|---|---|---|
| `name` | Yes | Full domain name. Wildcards work, for example `*.home.example.com` |
| `type` | Yes | `A` (IPv4) or `AAAA` (IPv6) |
| `iface` | Yes | The interface to read the address from, for example `pppoe-out1` or `bridge` |
| `private` | No | `true` allows private/CGNAT addresses (10/8, 172.16/12, 192.168/16, 100.64/10). They are skipped by default |

**Finding interface names:** in WinBox, open **IP → Addresses** (IPv4) or **IPv6 → Addresses** (IPv6). The **Interface** column shows the name to use. In the terminal: `/ip address print` or `/ipv6 address print`.

Notes:

- A records use the first valid IPv4 on the interface. AAAA records use the first global, non-deprecated IPv6 (`fe80::` and `fc00::/7` are skipped).
- Existing records only get a new IP and TTL; their Cloudflare proxy (orange cloud) setting is left alone. New records are created as DNS only.
- One record per name and type.
- Many names on one IP: let the script update one record, and in Cloudflare add the other names as **CNAME** records pointing to it. When the IP changes, the script makes one API call.

## Step 4: Install the script

1. Check your RouterOS version: WinBox **System → Resources**, or `/system resource print`. It must be 7.13 or newer.
2. Upload your edited `cf-ddns.rsc` to the router's `CFDDNS/` folder (same way as the token in step 2).
3. In the terminal, run:

```
/system script add name=cf-ddns policy=read,write,test,ftp source=[/file get CFDDNS/cf-ddns.rsc contents]
```

To update the script later, upload the new file and run:

```
/system script set cf-ddns source=[/file get CFDDNS/cf-ddns.rsc contents]
```

Without uploading: in WinBox open **System → Scripts**, click **+**, name it `cf-ddns`, tick **read**, **write**, **test** and **ftp**, paste the whole file into **Source** and click **OK**.

## Step 5: Test with a dry run, then go live

Run it once with `dry=true`:

```
/system script run cf-ddns
/file print detail where name="CFDDNS/history.log"
```

If the run command prints `syntax error` or another error, the script did not run. See [Troubleshooting](#troubleshooting).

history.log should contain lines like:

```
2026-12-06 18:40:01 DRY A wan1.home.example.com: would create, (none) -> 203.0.113.10 (pppoe-out1)
2026-12-06 18:40:02 DRY AAAA v6.home.example.com: would update 0123abcd..., 2001:db8::1 -> 2001:db8::2 (bridge)
2026-12-06 18:40:02 SKIP A wan2.home.example.com: no usable address on pppoe-out2
```

When the IPs and names look right:

1. Change `:local dry true` to `:local dry false` and update the script (step 4).
2. Run `/system script run cf-ddns` once. history.log should show `CREATE` or `UPDATE`, and the records appear under **DNS → Records** in Cloudflare.
3. Add a scheduler so it runs every minute:

```
/system scheduler add name=cf-ddns interval=1m on-event="/system script run cf-ddns" policy=read,write,test,ftp
```

## Reading history.log

Each line is: `date time ACTION TYPE name: details`

| Action | Meaning |
|---|---|
| `CREATE` | The record did not exist and was created |
| `UPDATE` | The IP changed and the record was updated |
| `SKIP` | No usable address on the interface (logged once each time this starts happening) |
| `FAIL` | API call or other error; retried on the next run |
| `DRY` | What would happen, in dry-run mode |

## Troubleshooting

| Symptom | What to check |
|---|---|
| Nothing in history.log after a run | Run `/system script run cf-ddns` in the terminal and read the error it prints. Check the RouterOS version (7.13+) |
| `token file CFDDNS/token.txt not found` | File and folder names are case sensitive. Check with `/file print` |
| `lookup failed` or `status 400/403` | The token is wrong, expired, or not allowed to edit this zone. Check the Zone ID too |
| `SKIP ... no usable address` | Wrong interface name, the interface is down, or (for A records) its address is private/CGNAT |
| `previous run still active` | An earlier run was interrupted. The lock is cleared automatically after 5 skipped runs |
| Comments look garbled after pasting | Use the English `cf-ddns.rsc`; the code is the same in every language |

More details:

- Failures also go to the system log: `/log print where message~"cf-ddns"`
- Last IP pushed for each record: `:global CfDdnsCache; :put $CfDdnsCache`
- Force a full re-check on the next run: `:global CfDdnsCache; :set CfDdnsCache`

## FAQ

**Is the free Cloudflare plan enough?** Yes.

**Can I use one name for a wildcard certificate?** Wildcards in DNS must be a whole label (`*.home.example.com`). `*-wan.home.example.com` is not valid. For names like `a-wan.home.example.com`, create CNAMEs pointing to a record the script updates; a `*.home.example.com` certificate covers them.

**Does it work with a dynamic IPv6 prefix?** Yes. Point an AAAA record at the interface that holds the address from your prefix (often `bridge`).

**Does the token appear in exports or backups?** No, it is not in `/export` output. It is a normal file on the router, so anyone who can copy the router's files (WinBox **Files**, scp) can read it. Keep router access locked down.

## License

MIT
