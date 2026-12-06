# cf-ddns - خدمة DDNS من Cloudflare لأجهزة MikroTik RouterOS: سكربت واحد وجدول واحد لتحديث عدة سجلات
# RouterOS 7.13 أو أحدث (تم الاختبار على 7.25.2)
# الدليل وخطوات الإعداد: https://github.com/czwstc/routeros-cloudflare-ddns
#
# كل ملفات الراوتر موجودة في المجلد CFDDNS/:
#   CFDDNS/token.txt    رمز Cloudflare API، سطر واحد فقط. الرمز ليس داخل السكربت،
#                       لذلك لا يظهر أبدًا في /export أو في Git.
#   CFDDNS/history.log  سجل التشغيل (create وupdate وskip وfail وdry-run). يحتفظ بآخر 16 KB تقريبًا.
#
# طريقة الاستخدام:
#   1. أنشئ الملف CFDDNS/token.txt على الراوتر (راجع README).
#   2. عدّل zone وجدول records بالأسفل.
#   3. اترك dry=true وشغّل: /system script run cf-ddns   ثم اقرأ CFDDNS/history.log
#   4. إذا كانت النتيجة صحيحة، اجعل dry=false وأضف المجدول (راجع README).
#
# ماذا يفعل:
#   - يبحث عن كل سجل بالاسم والنوع، فلا تحتاج إلى معرّف السجل. إذا لم يوجد السجل يُنشئه
#     (DNS فقط، بدون proxy).
#   - لا يستدعي الـ API إلا عند تغيّر عنوان IP. آخر عنوان أُرسل يُحفظ في متغير عام، ويُطابَق
#     مع Cloudflare كل recheckRuns مرة تشغيل.
#   - يتخطى الواجهة التي ليس عليها عنوان. سجلات A تتخطى افتراضيًا العناوين الخاصة وعناوين CGNAT
#     (10/8 و172.16/12 و192.168/16 و100.64/10)؛ أضف private=true إلى السجل للسماح بها.
#   - سجل AAAA يأخذ أول عنوان IPv6 عام وغير منتهي الصلاحية على الواجهة (مع تخطي fe80/fc/fd).
#   - فشل سجل واحد لا يؤثر على البقية، ويُعاد المحاولة في التشغيل التالي. قفل التشغيل يمنع التشغيل المتزامن،
#     والقفل العالق يُزال تلقائيًا بعد 5 مرات تخطٍّ.
#   - الأخطاء تُسجَّل بمستوى warning (كثير من الراوترات لا تحفظ info/error للسكربتات في الذاكرة)
#     وتُكتب أيضًا في history.log.

# ===== الإعدادات =====
# Zone ID: لوحة تحكم Cloudflare <- نطاقك <- صفحة Overview، العمود الأيمن
:local zone "YOUR_ZONE_ID"
:local dir "CFDDNS"
:local ttl 120
:local dry true
:local recheckRuns 360

# name: اسم النطاق الكامل؛ type: A أو AAAA؛ iface: الواجهة التي يؤخذ منها العنوان
# private=true (اختياري): السماح بالعناوين الخاصة وعناوين CGNAT
# يمكن للاسم نفسه أن يكون له سطر A وسطر AAAA؛ سجل واحد لكل اسم ونوع.
:local records {
  {name="wan1.home.example.com"; type="A"; iface="pppoe-out1"};
  {name="wan2.home.example.com"; type="A"; iface="pppoe-out2"};
  {name="v6.home.example.com"; type="AAAA"; iface="bridge"}
}
# ===== نهاية الإعدادات =====

:local tokenFile ($dir . "/token.txt")
:local histFile ($dir . "/history.log")

# إضافة سطر إلى history.log: $hist file=<المسار> msg=<النص>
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
  # التأكد من وجود المجلد CFDDNS
  :if ([:len [/file find where name=$dir]] = 0) do={/file add name=$dir type=directory}

  :set CfDdnsRuns ($CfDdnsRuns + 1)
  :if ($CfDdnsRuns >= $recheckRuns) do={:set CfDdnsRuns 0; :set CfDdnsCache [:toarray ""]}

  # قراءة الرمز (مع حذف فواصل الأسطر والمسافات)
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
      # 1) جلب العنوان الحالي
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
          # 2) البحث عن السجل بالاسم والنوع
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
            # 3) التحديث أو الإنشاء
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
