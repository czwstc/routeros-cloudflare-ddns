# cf-ddns - DDNS Cloudflare pour MikroTik RouterOS : un script, un tableau, plusieurs enregistrements
# RouterOS 7.13+ (testé sur 7.25.2)
# Guide et installation : https://github.com/czwstc/routeros-cloudflare-ddns
#
# Les fichiers du routeur sont dans le dossier CFDDNS/ :
#   CFDDNS/token.txt    Jeton d'API Cloudflare, une seule ligne. Il n'est pas dans le script,
#                       il n'apparaît donc jamais dans /export ni dans Git.
#   CFDDNS/history.log  Historique des exécutions (create, update, skip, fail, dry-run). Garde les ~16 derniers Ko.
#
# Utilisation :
#   1. Créez CFDDNS/token.txt sur le routeur (voir README).
#   2. Modifiez "zone" et le tableau "records" ci-dessous.
#   3. Laissez dry=true et lancez : /system script run cf-ddns   puis lisez CFDDNS/history.log
#   4. Si tout est correct, passez dry=false et ajoutez le planificateur (voir README).
#
# Fonctionnement :
#   - Cherche chaque enregistrement par nom et type : aucun ID d'enregistrement à fournir. S'il
#     n'existe pas, il est créé (DNS uniquement, sans proxy).
#   - N'appelle l'API que si l'IP change. La dernière IP envoyée est gardée dans une variable globale
#     et revérifiée auprès de Cloudflare toutes les "recheckRuns" exécutions.
#   - Ignore une interface sans adresse. Les enregistrements A ignorent par défaut les adresses privées/CGNAT
#     (10/8, 172.16/12, 192.168/16, 100.64/10) ; ajoutez private=true à un enregistrement pour les autoriser.
#   - AAAA utilise la première IPv6 globale et non obsolète de l'interface (fe80/fc/fd ignorées).
#   - Un enregistrement en échec n'affecte pas les autres et sera retenté à l'exécution suivante. Un verrou
#     empêche les exécutions simultanées ; un verrou orphelin est levé après 5 exécutions ignorées.
#   - Les échecs sont journalisés au niveau "warning" (beaucoup de routeurs ne gardent pas en mémoire les
#     info/error des scripts) et écrits aussi dans history.log.

# ===== Paramètres =====
# Zone ID : tableau de bord Cloudflare -> votre domaine -> page Overview (Vue d'ensemble), colonne de droite
:local zone "YOUR_ZONE_ID"
:local dir "CFDDNS"
:local ttl 120
:local dry true
:local recheckRuns 360

# name : nom de domaine complet ; type : A ou AAAA ; iface : interface d'où lire l'adresse
# private=true (facultatif) : autorise les adresses privées/CGNAT
# Un même nom peut avoir une ligne A et une ligne AAAA ; un enregistrement par nom et par type.
:local records {
  {name="wan1.home.example.com"; type="A"; iface="pppoe-out1"};
  {name="wan2.home.example.com"; type="A"; iface="pppoe-out2"};
  {name="v6.home.example.com"; type="AAAA"; iface="bridge"}
}
# ===== Fin des paramètres =====

:local tokenFile ($dir . "/token.txt")
:local histFile ($dir . "/history.log")

# Ajoute une ligne à history.log : $hist file=<chemin> msg=<texte>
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
  # Vérifie que le dossier CFDDNS existe
  :if ([:len [/file find where name=$dir]] = 0) do={/file add name=$dir type=directory}

  :set CfDdnsRuns ($CfDdnsRuns + 1)
  :if ($CfDdnsRuns >= $recheckRuns) do={:set CfDdnsRuns 0; :set CfDdnsCache [:toarray ""]}

  # Lit le jeton (supprime sauts de ligne et espaces)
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
      # 1) Récupère l'adresse actuelle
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
          # 2) Cherche l'enregistrement par nom et type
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
            # 3) Met à jour ou crée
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
