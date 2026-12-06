# cf-ddns —— MikroTik RouterOS 的 Cloudflare DDNS：一個腳本、一張表，更新多筆記錄
# RouterOS 7.13+（在 7.25.2 上測試）
# 說明與安裝步驟：https://github.com/czwstc/routeros-cloudflare-ddns
#
# 路由器上的檔案都放在 CFDDNS/ 資料夾：
#   CFDDNS/token.txt    Cloudflare API Token，只有 Token 一行。Token 不在腳本裡，
#                       所以不會出現在 /export 和 Git 裡。
#   CFDDNS/history.log  執行紀錄（建立、更新、略過、失敗、dry-run），只保留最近約 16 KB。
#
# 用法：
#   1. 在路由器上建立 CFDDNS/token.txt（見 README）。
#   2. 修改下方的 zone 和 records 表。
#   3. 先保持 dry=true 執行：/system script run cf-ddns，然後查看 CFDDNS/history.log。
#   4. 確認無誤後改成 dry=false，再加上排程（見 README）。
#
# 行為：
#   - 依名稱和類型查找記錄，不需要 record ID。記錄不存在就自動建立（僅 DNS，不啟用代理）。
#   - IP 沒變就不呼叫 API。上次推送的 IP 存在全域變數裡，每 recheckRuns 次執行和 Cloudflare 核對一次。
#   - 介面沒有位址就略過。A 記錄預設略過私有/CGNAT 位址（10/8、172.16/12、192.168/16、100.64/10），
#     某筆記錄要允許這些位址可加 private=true。
#   - AAAA 取介面上第一個公網、未過期的 IPv6（略過 fe80/fc/fd）。
#   - 一筆記錄失敗不影響其他記錄，下次執行重試。有執行鎖防止重疊執行，殘留的鎖連續略過 5 次後自動解除。
#   - 失敗以 warning 等級寫入日誌（很多路由器不在記憶體中保留腳本的 info/error），同時寫進 history.log。

# ===== 設定 =====
# Zone ID：Cloudflare 後台 → 你的網域 → 概觀（Overview）頁右側
:local zone "YOUR_ZONE_ID"
:local dir "CFDDNS"
:local ttl 120
:local dry true
:local recheckRuns 360

# name：完整網域名稱；type：A 或 AAAA；iface：從哪個介面取位址
# private=true（選用）：允許私有/CGNAT 位址
# 同一個名稱可以有一行 A 和一行 AAAA；同一名稱同一類型只支援一筆記錄。
:local records {
  {name="wan1.home.example.com"; type="A"; iface="pppoe-out1"};
  {name="wan2.home.example.com"; type="A"; iface="pppoe-out2"};
  {name="v6.home.example.com"; type="AAAA"; iface="bridge"}
}
# ===== 設定結束 =====

:local tokenFile ($dir . "/token.txt")
:local histFile ($dir . "/history.log")

# 在 history.log 追加一行：$hist file=<路徑> msg=<內容>
:local hist do={
  :local line ([/system clock get date] . " " . [/system clock get time] . " " . $msg . "\n")
  :local fid [/file find where name=$file]
  :if ([:len $fid] = 0) do={
    /file add name=$file contents=$line
  } else={
    :local c ([/file get ($fid->0) contents] . $line)
    :local max 16000
    :if ([:len $c] > $max) do={
      :set c [:pick $c ([:len $c] - $max) [:len $c]]
      :set c [:pick $c ([:find $c "\n"] + 1) [:len $c]]
    }
    /file set ($fid->0) contents=$c
  }
}

:global CfDdnsCache
:global CfDdnsBusy
:global CfDdnsRuns
:global CfDdnsSkip
:if ([:typeof $CfDdnsCache] != "array") do={:set CfDdnsCache [:toarray ""]}
:if ([:typeof $CfDdnsRuns] != "num") do={:set CfDdnsRuns 0}
:if ([:typeof $CfDdnsSkip] != "num") do={:set CfDdnsSkip 0}

:if ($CfDdnsBusy = true && $CfDdnsSkip >= 5) do={
  :set CfDdnsBusy false
  :log warning "cf-ddns: stale lock cleared"
}
:if ($CfDdnsBusy = true) do={
  :set CfDdnsSkip ($CfDdnsSkip + 1)
  :log warning "cf-ddns: previous run still active, skipped"
} else={
:set CfDdnsBusy true
:set CfDdnsSkip 0
:onerror err in={
  # 確保 CFDDNS 資料夾存在
  :if ([:len [/file find where name=$dir]] = 0) do={/file add name=$dir type=directory}

  :set CfDdnsRuns ($CfDdnsRuns + 1)
  :if ($CfDdnsRuns >= $recheckRuns) do={:set CfDdnsRuns 0; :set CfDdnsCache [:toarray ""]}

  # 讀取 Token（去掉換行和空白）
  :local fid [/file find where name=$tokenFile]
  :if ([:len $fid] = 0) do={:error "token file $tokenFile not found"}
  :local raw [/file get ($fid->0) contents]
  :local token ""
  :for k from=0 to=([:len $raw] - 1) do={
    :local c [:pick $raw $k]
    :if ($c != "\n" && $c != "\r" && $c != " " && $c != "\t") do={:set token ($token . $c)}
  }
  :if ([:len $token] = 0) do={:error "token file is empty"}

  :local base ("https://api.cloudflare.com/client/v4/zones/" . $zone . "/dns_records")
  :local hdr ("Authorization: Bearer " . $token . ",Content-Type: application/json")

  :foreach rec in=$records do={
    :local name ($rec->"name")
    :local type ($rec->"type")
    :local iface ($rec->"iface")
    :local key ($type . " " . $name)
    :onerror e in={
      # 1) 取得目前位址
      :local ip ""
      :if ($type = "A") do={
        :foreach a in=[/ip address find where interface=$iface and !disabled and !invalid] do={
          :if ($ip = "") do={
            :local v [/ip address get $a address]
            :set v [:pick $v 0 [:find $v "/"]]
            :local priv ($v ~ "^(10\\.|192\\.168\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.)")
            :if (!$priv || ($rec->"private") = true) do={:set ip $v}
          }
        }
      } else={
        :foreach a in=[/ipv6 address find where interface=$iface and global and !deprecated and !disabled and !invalid] do={
          :if ($ip = "") do={
            :local v [:tostr [/ipv6 address get $a address]]
            :set v [:pick $v 0 [:find $v "/"]]
            :if (!($v ~ "^(fe80|fc|fd)")) do={:set ip $v}
          }
        }
      }

      :if ($ip = "") do={
        :if (($CfDdnsCache->$key) != "-") do={
          :log warning ("cf-ddns: " . $key . ": no usable address on " . $iface . ", skipped")
          $hist file=$histFile msg=("SKIP " . $key . ": no usable address on " . $iface)
          :set ($CfDdnsCache->$key) "-"
        }
      } else={
        :if (($CfDdnsCache->$key) != $ip) do={
          # 2) 依名稱和類型查找記錄
          :local enc ""
          :for k from=0 to=([:len $name] - 1) do={
            :local c [:pick $name $k]
            :if ($c = "*") do={:set enc ($enc . "%2A")} else={:set enc ($enc . $c)}
          }
          :local r [/tool fetch url=($base . "?type=" . $type . "&name=" . $enc) http-header-field=$hdr check-certificate=yes output=user as-value]
          :local j [:deserialize from=json value=($r->"data")]
          :if (($j->"success") != true) do={:error "lookup failed"}
          :local res ($j->"result")
          :local id ""
          :local cur "(none)"
          :if ([:len $res] > 0) do={
            :set id (($res->0)->"id")
            :set cur (($res->0)->"content")
            :if ([:len $res] > 1) do={:log warning ("cf-ddns: " . $key . " has more than one record, updating the first")}
          }

          :if ($cur = $ip) do={
            :set ($CfDdnsCache->$key) $ip
            :if ($dry) do={$hist file=$histFile msg=("DRY " . $key . ": already " . $ip . " (" . $iface . ")")}
          } else={
            # 3) 更新或建立
            :if ($dry) do={
              :local act "create"
              :if ($id != "") do={:set act ("update " . $id)}
              $hist file=$histFile msg=("DRY " . $key . ": would " . $act . ", " . $cur . " -> " . $ip . " (" . $iface . ")")
            } else={
              :local body
              :local resp
              :if ($id != "") do={
                :set body ("{\"content\":\"" . $ip . "\",\"ttl\":" . $ttl . "}")
                :set resp [/tool fetch url=($base . "/" . $id) http-method=patch http-header-field=$hdr http-data=$body check-certificate=yes output=user as-value]
              } else={
                :set body ("{\"type\":\"" . $type . "\",\"name\":\"" . $name . "\",\"content\":\"" . $ip . "\",\"ttl\":" . $ttl . ",\"proxied\":false}")
                :set resp [/tool fetch url=$base http-method=post http-header-field=$hdr http-data=$body check-certificate=yes output=user as-value]
              }
              :local jr [:deserialize from=json value=($resp->"data")]
              :if (($jr->"success") != true) do={:error "update failed"}
              :set ($CfDdnsCache->$key) $ip
              :local act "UPDATE"
              :if ($id = "") do={:set act "CREATE"}
              :log info ("cf-ddns: " . $key . " " . $act . " " . $cur . " -> " . $ip)
              $hist file=$histFile msg=($act . " " . $key . ": " . $cur . " -> " . $ip . " (" . $iface . ")")
            }
          }
        }
      }
    } do={
      :log warning ("cf-ddns: " . $key . ": " . $e)
      $hist file=$histFile msg=("FAIL " . $key . ": " . $e)
    }
  }
} do={
  :log warning ("cf-ddns: " . $err)
  :onerror e2 in={$hist file=$histFile msg=("FAIL run: " . $err)} do={}
}
:set CfDdnsBusy false
}
