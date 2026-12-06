# cf-ddns —— MikroTik RouterOS के लिए Cloudflare DDNS: एक स्क्रिप्ट, एक टेबल, कई रिकॉर्ड
# RouterOS 7.13+ (7.25.2 पर परीक्षण किया गया)
# गाइड और सेटअप के चरण: https://github.com/czwstc/routeros-cloudflare-ddns
#
# राउटर पर सभी फ़ाइलें CFDDNS/ फ़ोल्डर में रहती हैं:
#   CFDDNS/token.txt    Cloudflare API टोकन, सिर्फ़ एक लाइन। टोकन स्क्रिप्ट में नहीं है,
#                       इसलिए यह /export या Git में कभी नहीं दिखता।
#   CFDDNS/history.log  रन का इतिहास (create, update, skip, fail, dry-run)। लगभग आख़िरी 16 KB रखता है।
#
# इस्तेमाल का तरीका:
#   1. राउटर पर CFDDNS/token.txt बनाएँ (README देखें)।
#   2. नीचे zone और records टेबल बदलें।
#   3. dry=true रखकर चलाएँ: /system script run cf-ddns, फिर CFDDNS/history.log पढ़ें।
#   4. सब ठीक हो तो dry=false करें और scheduler जोड़ें (README देखें)।
#
# यह क्या करता है:
#   - हर रिकॉर्ड को नाम और टाइप से ढूँढता है, इसलिए record ID की ज़रूरत नहीं। रिकॉर्ड न हो तो बना देता है
#     (सिर्फ़ DNS, proxy बंद)।
#   - IP बदलने पर ही API बुलाता है। पिछली बार भेजा गया IP global variable में रहता है और हर
#     recheckRuns रन के बाद Cloudflare से मिलाया जाता है।
#   - जिस interface पर address न हो उसे छोड़ देता है। A रिकॉर्ड डिफ़ॉल्ट रूप से private/CGNAT address
#     (10/8, 172.16/12, 192.168/16, 100.64/10) छोड़ते हैं; इन्हें अनुमति देने के लिए private=true लगाएँ।
#   - AAAA के लिए interface का पहला global, non-deprecated IPv6 लिया जाता है (fe80/fc/fd छोड़े जाते हैं)।
#   - एक रिकॉर्ड फ़ेल हो तो बाकी पर असर नहीं पड़ता, अगली बार फिर कोशिश होती है। Run lock एक साथ दो रन
#     रोकता है; अटका हुआ lock 5 बार skip होने के बाद अपने आप हट जाता है।
#   - फ़ेल होने पर "warning" लेवल पर लॉग होता है (कई राउटर स्क्रिप्ट के info/error मेमोरी में नहीं रखते)
#     और history.log में भी लिखा जाता है।

# ===== सेटिंग्स =====
# Zone ID: Cloudflare डैशबोर्ड -> आपका डोमेन -> Overview पेज, दाईं ओर
:local zone "YOUR_ZONE_ID"
:local dir "CFDDNS"
:local ttl 120
:local dry true
:local recheckRuns 360

# name: पूरा डोमेन नाम; type: A या AAAA; iface: जिस interface से address लेना है
# private=true (वैकल्पिक): private/CGNAT address की अनुमति
# एक नाम के लिए एक A लाइन और एक AAAA लाइन हो सकती है; हर नाम और टाइप का एक ही रिकॉर्ड।
:local records {
  {name="wan1.home.example.com"; type="A"; iface="pppoe-out1"};
  {name="wan2.home.example.com"; type="A"; iface="pppoe-out2"};
  {name="v6.home.example.com"; type="AAAA"; iface="bridge"}
}
# ===== सेटिंग्स समाप्त =====

:local tokenFile ($dir . "/token.txt")
:local histFile ($dir . "/history.log")

# history.log में एक लाइन जोड़ें: $hist file=<path> msg=<text>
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
  # पक्का करें कि CFDDNS फ़ोल्डर मौजूद है
  :if ([:len [/file find where name=$dir]] = 0) do={/file add name=$dir type=directory}

  :set CfDdnsRuns ($CfDdnsRuns + 1)
  :if ($CfDdnsRuns >= $recheckRuns) do={:set CfDdnsRuns 0; :set CfDdnsCache [:toarray ""]}

  # टोकन पढ़ें (line break और space हटाएँ)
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
      # 1) मौजूदा address लें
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
          # 2) नाम और टाइप से रिकॉर्ड ढूँढें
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
            # 3) अपडेट करें या बनाएँ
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
