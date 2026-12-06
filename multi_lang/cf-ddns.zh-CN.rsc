# cf-ddns —— MikroTik RouterOS 的 Cloudflare DDNS：一个脚本、一张表，更新多条记录
# RouterOS 7.13+（在 7.25.2 上测试）
# 说明和安装步骤：https://github.com/czwstc/routeros-cloudflare-ddns
#
# 路由器上的文件都放在 CFDDNS/ 文件夹：
#   CFDDNS/token.txt    Cloudflare API Token，只有 Token 一行。Token 不在脚本里，
#                       所以不会出现在 /export 和 Git 里。
#   CFDDNS/history.log  运行历史（创建、更新、跳过、失败、dry-run），只保留最近约 16 KB。
#
# 用法：
#   1. 在路由器上建好 CFDDNS/token.txt（见 README）。
#   2. 修改下面的 zone 和 records 表。
#   3. 先保持 dry=true 运行：/system script run cf-ddns，然后看 CFDDNS/history.log。
#   4. 没问题后改成 dry=false，再加计时器（见 README）。
#
# 行为：
#   - 按名字和类型查找记录，不需要 record ID。记录不存在就自动创建（仅 DNS，不开代理）。
#   - IP 没变就不调用 API。上次推送的 IP 存在全局变量里，每 recheckRuns 次运行和 Cloudflare 核对一次。
#   - 接口没有地址就跳过。A 记录默认跳过私网/CGNAT 地址（10/8、172.16/12、192.168/16、100.64/10），
#     某条记录要允许这些地址可加 private=true。
#   - AAAA 取接口上第一个公网、未过期的 IPv6（跳过 fe80/fc/fd）。
#   - 一条记录失败不影响其他记录，下次运行重试。有运行锁防止重叠运行，残留的锁连续跳过 5 次后自动解除。
#   - 失败用 warning 级别写日志（很多路由器不在内存里保存脚本的 info/error），同时写进 history.log。

# ===== 配置 =====
# Zone ID：Cloudflare 后台 → 你的域名 → 概述（Overview）页右侧
:local zone "YOUR_ZONE_ID"
:local dir "CFDDNS"
:local ttl 120
:local dry true
:local recheckRuns 360

# name：完整域名；type：A 或 AAAA；iface：从哪个接口取地址
# private=true（可选）：允许私网/CGNAT 地址
# 同一个名字可以有一行 A 和一行 AAAA；同一名字同一类型只支持一条记录。
:local records {
  {name="wan1.home.example.com"; type="A"; iface="pppoe-out1"};
  {name="wan2.home.example.com"; type="A"; iface="pppoe-out2"};
  {name="v6.home.example.com"; type="AAAA"; iface="bridge"}
}
# ===== 配置结束 =====

:local tokenFile ($dir . "/token.txt")
:local histFile ($dir . "/history.log")

# 往 history.log 追加一行：$hist file=<路径> msg=<内容>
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
  # 确保 CFDDNS 文件夹存在
  :if ([:len [/file find where name=$dir]] = 0) do={/file add name=$dir type=directory}

  :set CfDdnsRuns ($CfDdnsRuns + 1)
  :if ($CfDdnsRuns >= $recheckRuns) do={:set CfDdnsRuns 0; :set CfDdnsCache [:toarray ""]}

  # 读取 Token（去掉换行和空格）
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
      # 1) 取当前地址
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
          # 2) 按名字和类型查找记录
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
            # 3) 更新或创建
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
