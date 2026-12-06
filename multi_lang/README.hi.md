# RouterOS Cloudflare DDNS

[English](../README.md) | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-TW.md) | [日本語](README.ja.md) | **हिन्दी** | [Español](README.es.md) | [العربية](README.ar.md) | [Français](README.fr.md)

MikroTik RouterOS 7 के लिए Cloudflare DDNS स्क्रिप्ट। **एक स्क्रिप्ट और एक टेबल से कई इंटरफ़ेस के कई DNS रिकॉर्ड हमेशा अपडेट रहते हैं**, जैसे दो PPPoE लाइन और एक IPv6 LAN।

- record ID ढूँढने की ज़रूरत नहीं: रिकॉर्ड नाम से ढूँढे जाते हैं, और न हों तो बना दिए जाते हैं
- A (IPv4) और AAAA (IPv6) रिकॉर्ड; एक नाम के दोनों हो सकते हैं
- Cloudflare API को सिर्फ़ IP बदलने पर बुलाता है, और डिफ़ॉल्ट रूप से हर 6 घंटे में दोबारा जाँचता है
- API टोकन राउटर पर एक अलग फ़ाइल में रहता है, स्क्रिप्ट, `/export` या Git में कभी नहीं
- हर create, update, skip और failure `CFDDNS/history.log` में लिखा जाता है
- **RouterOS 7.13 या नया** चाहिए

## विषय-सूची

- [यह कैसे काम करता है](#how)
- [फ़ाइलें](#files)
- [चरण 1: Cloudflare सेट करें](#step1)
- [चरण 2: टोकन राउटर पर रखें](#step2)
- [चरण 3: स्क्रिप्ट की सेटिंग्स बदलें](#step3)
- [चरण 4: स्क्रिप्ट इंस्टॉल करें](#step4)
- [चरण 5: पहले dry-run से जाँचें, फिर चालू करें](#step5)
- [history.log कैसे पढ़ें](#history)
- [समस्या निवारण](#troubleshooting)
- [अक्सर पूछे जाने वाले सवाल](#faq)

<a id="how"></a>
## यह कैसे काम करता है

आपका इंटरनेट प्रदाता (ISP) राउटर को एक पब्लिक IP देता है जो कभी भी बदल सकता है। DDNS (डायनामिक DNS) यह पक्का करता है कि कोई डोमेन नाम, जैसे `home.example.com`, हमेशा मौजूदा IP की ओर इशारा करे। स्क्रिप्ट हर मिनट अपनी टेबल के हर इंटरफ़ेस का address पढ़ती है। address बदलने पर वह Cloudflare से उससे जुड़ा DNS रिकॉर्ड अपडेट करवाती है।

<a id="files"></a>
## फ़ाइलें

| फ़ाइल | क्या है |
|---|---|
| [`cf-ddns.hi.rsc`](cf-ddns.hi.rsc) | स्क्रिप्ट, हिन्दी टिप्पणियों के साथ। सेटिंग्स फ़ाइल की शुरुआत में हैं |
| [`../cf-ddns.rsc`](../cf-ddns.rsc) | अंग्रेज़ी टिप्पणियों वाला संस्करण। हर भाषा में कोड एक जैसा है; सिर्फ़ टिप्पणियाँ अलग हैं |
| [`../CHANGELOG.md`](../CHANGELOG.md) | बदलावों का इतिहास |

राउटर पर स्क्रिप्ट `CFDDNS/` नाम का फ़ोल्डर इस्तेमाल करती है:

| राउटर पर फ़ाइल | सामग्री | कौन बनाता है |
|---|---|---|
| `CFDDNS/cf-ddns.rsc` | अपलोड की गई स्क्रिप्ट फ़ाइल (इंस्टॉल के बाद हटा सकते हैं) | आप |
| `CFDDNS/token.txt` | आपका Cloudflare API टोकन | आप |
| `CFDDNS/history.log` | रन का इतिहास, लगभग आख़िरी 16 KB | स्क्रिप्ट |

<a id="step1"></a>
## चरण 1: Cloudflare सेट करें

अगर आपका डोमेन पहले से Cloudflare पर है, तो 1.1 और 1.2 छोड़ दें।

### 1.1 खाता बनाएँ और डोमेन जोड़ें

1. <https://dash.cloudflare.com/sign-up> पर साइन अप करें और अपना ईमेल सत्यापित करें।
2. डैशबोर्ड पर **Add a domain** (कभी-कभी **Add site**) पर क्लिक करें, अपना डोमेन (जैसे `example.com`) लिखें और आगे बढ़ें।
3. **Free** प्लान चुनें।
4. Cloudflare आपके मौजूदा DNS रिकॉर्ड स्कैन करता है। सूची जाँचें और आगे बढ़ें।

### 1.2 डोमेन के nameserver Cloudflare पर करें

1. Cloudflare दो nameserver दिखाता है, जैसे `ada.ns.cloudflare.com` और `bob.ns.cloudflare.com`।
2. जहाँ से आपने डोमेन ख़रीदा है (आपका registrar, जैसे GoDaddy, Hostinger, Namecheap) वहाँ लॉग इन करें। डोमेन की nameserver (DNS server) सेटिंग ढूँढें और पुराने nameserver की जगह Cloudflare वाले दोनों डालें।
3. Cloudflare पर वापस आकर **Check nameservers** पर क्लिक करें। इसमें कुछ मिनट से 24 घंटे तक लग सकते हैं। पूरा होने पर डोमेन **Active** दिखेगा और Cloudflare आपको ईमेल भेजेगा।

### 1.3 अपना Zone ID ढूँढें

1. डैशबोर्ड में अपने डोमेन पर क्लिक करें।
2. **Overview** पेज पर थोड़ा नीचे स्क्रॉल करें। दाईं ओर के कॉलम में **API** सेक्शन में **Zone ID** है। कॉपी करने के लिए उस पर क्लिक करें।

Zone ID गुप्त नहीं है। उसके पास दिखने वाले Account ID की ज़रूरत नहीं है।

### 1.4 API टोकन बनाएँ

1. ऊपर दाईं ओर प्रोफ़ाइल आइकन → **My Profile** → **API Tokens** पर जाएँ, या <https://dash.cloudflare.com/profile/api-tokens> खोलें।
2. **Create Token** पर क्लिक करें।
3. **Edit zone DNS** के सामने **Use template** पर क्लिक करें।
4. **Zone Resources** में `Include` → `Specific zone` → अपना डोमेन चुनें। "All zones" न चुनें: टोकन लीक होने पर भी सिर्फ़ यही डोमेन प्रभावित होगा।
5. **Continue to summary** → **Create Token** पर क्लिक करें।
6. **टोकन अभी कॉपी कर लें।** Cloudflare इसे सिर्फ़ एक बार दिखाता है। खो जाए तो नया बनाना होगा।

टोकन को पासवर्ड की तरह संभालें: जिसके पास यह है, वह इस डोमेन का DNS बदल सकता है।

### 1.5 अपने DNS नाम तय करें

हर इंटरफ़ेस के लिए एक नाम चुनें, जैसे:

| नाम | टाइप | इंटरफ़ेस |
|---|---|---|
| `wan1.home.example.com` | A | `pppoe-out1` |
| `wan2.home.example.com` | A | `pppoe-out2` |
| `v6.home.example.com` | AAAA | `bridge` |

ये रिकॉर्ड Cloudflare में पहले से बनाने की ज़रूरत नहीं। स्क्रिप्ट पहली असली रन में इन्हें बना देती है।

<a id="step2"></a>
## चरण 2: टोकन राउटर पर रखें

### token.txt का फ़ॉर्मेट

फ़ाइल में **सिर्फ़ टोकन, एक लाइन में** होना चाहिए: कोई quotes नहीं, `token=` नहीं, और कुछ नहीं।

```
AbCdEf0123456789-example-token-not-real
```

पढ़ते समय space और line break हटा दिए जाते हैं, इसलिए आख़िर में newline हो तो भी ठीक है।

### तरीका A: फ़ाइल अपलोड करें (सुझाया गया)

इस तरह टोकन टर्मिनल हिस्ट्री में नहीं रहता।

1. अपने कंप्यूटर पर `token.txt` नाम की टेक्स्ट फ़ाइल बनाएँ और उसमें टोकन पेस्ट करें।
2. इनमें से किसी तरीके से राउटर पर अपलोड करें:
   - **WinBox या WebFig**: **Files** खोलें, `CFDDNS` नाम का फ़ोल्डर बनाएँ (अगर नहीं है), उसमें जाकर `token.txt` अपलोड करें (WinBox में drag-and-drop काम करता है)।
   - **scp**: `scp token.txt admin@<राउटर का IP>:CFDDNS/token.txt`
3. अपने कंप्यूटर से `token.txt` हटा दें।

### तरीका B: राउटर टर्मिनल में टाइप करें

WinBox में **New Terminal** पर क्लिक करें, फिर चलाएँ:

```
/file add name=CFDDNS type=directory
/file add name=CFDDNS/token.txt contents="आपका_टोकन"
/console clear-history
```

आख़िरी लाइन टर्मिनल हिस्ट्री साफ़ करती है, ताकि ऊपर वाले ऐरो से टोकन वापस न दिखे।

> `token.txt` को कभी Git में commit न करें। इस repository की `.gitignore` इसे पहले से ignore करती है।

<a id="step3"></a>
## चरण 3: स्क्रिप्ट की सेटिंग्स बदलें

[`cf-ddns.hi.rsc`](cf-ddns.hi.rsc) डाउनलोड करें (GitHub पर फ़ाइल खोलें और **Download raw file** पर क्लिक करें) और **उसका नाम बदलकर `cf-ddns.rsc` करें**। इसे टेक्स्ट एडिटर में खोलें और सिर्फ़ `===== सेटिंग्स =====` और `===== सेटिंग्स समाप्त =====` के बीच का हिस्सा बदलें:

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

| सेटिंग | मतलब |
|---|---|
| `zone` | चरण 1.3 वाला आपका Zone ID |
| `dir` | राउटर पर फ़ोल्डर। आम तौर पर इसे न बदलें |
| `ttl` | बनाए या अपडेट किए गए रिकॉर्ड का TTL (सेकंड में) |
| `dry` | `true`: Cloudflare में कुछ नहीं बदलता, सिर्फ़ history.log में लिखता है कि क्या करता। पहली रन के लिए `true` रखें |
| `recheckRuns` | इतनी रन के बाद Cloudflare से दोबारा जाँच करता है। 1 मिनट के scheduler पर 360 = 6 घंटे |

`records` की हर लाइन एक DNS रिकॉर्ड है। नया इंटरफ़ेस जोड़ना हो तो एक लाइन जोड़ें। आख़िरी लाइन को छोड़कर हर लाइन `;` पर ख़त्म होती है।

| फ़ील्ड | ज़रूरी | मतलब |
|---|---|---|
| `name` | हाँ | पूरा डोमेन नाम। Wildcard भी चलता है, जैसे `*.home.example.com` |
| `type` | हाँ | `A` (IPv4) या `AAAA` (IPv6) |
| `iface` | हाँ | जिस इंटरफ़ेस से address पढ़ना है, जैसे `pppoe-out1` या `bridge` |
| `private` | नहीं | `true` होने पर private/CGNAT address (10/8, 172.16/12, 192.168/16, 100.64/10) की अनुमति। डिफ़ॉल्ट रूप से ये छोड़े जाते हैं |

**इंटरफ़ेस के नाम कैसे देखें:** WinBox में **IP → Addresses** (IPv4) या **IPv6 → Addresses** (IPv6) खोलें। **Interface** कॉलम में वही नाम है जो लिखना है। टर्मिनल में: `/ip address print` या `/ipv6 address print`।

ध्यान दें:

- A रिकॉर्ड इंटरफ़ेस का पहला मान्य IPv4 लेते हैं। AAAA रिकॉर्ड पहला global, non-deprecated IPv6 लेते हैं (`fe80::` और `fc00::/7` छोड़े जाते हैं)।
- मौजूदा रिकॉर्ड में सिर्फ़ IP और TTL बदलते हैं; उनकी Cloudflare proxy (नारंगी बादल) सेटिंग नहीं छेड़ी जाती। नए रिकॉर्ड सिर्फ़ DNS के रूप में बनते हैं।
- हर नाम और टाइप के लिए एक ही रिकॉर्ड।
- एक IP पर कई नाम: स्क्रिप्ट से सिर्फ़ एक रिकॉर्ड अपडेट करवाएँ, और Cloudflare में बाकी नामों को उसकी ओर इशारा करते **CNAME** रिकॉर्ड के रूप में जोड़ें। IP बदलने पर स्क्रिप्ट सिर्फ़ एक API कॉल करेगी।

<a id="step4"></a>
## चरण 4: स्क्रिप्ट इंस्टॉल करें

1. RouterOS का वर्ज़न जाँचें: WinBox में **System → Resources**, या `/system resource print`। यह 7.13 या नया होना चाहिए।
2. बदली हुई `cf-ddns.rsc` को राउटर के `CFDDNS/` फ़ोल्डर में अपलोड करें (चरण 2 में टोकन की तरह)।
3. टर्मिनल में चलाएँ:

```
/system script add name=cf-ddns policy=read,write,test,ftp source=[/file get CFDDNS/cf-ddns.rsc contents]
```

बाद में स्क्रिप्ट अपडेट करनी हो तो नई फ़ाइल अपलोड करें और चलाएँ:

```
/system script set cf-ddns source=[/file get CFDDNS/cf-ddns.rsc contents]
```

बिना अपलोड किए: WinBox में **System → Scripts** खोलें, **+** पर क्लिक करें, नाम `cf-ddns` रखें, **read**, **write**, **test** और **ftp** पर टिक करें, पूरी फ़ाइल **Source** में पेस्ट करें और **OK** पर क्लिक करें।

<a id="step5"></a>
## चरण 5: पहले dry-run से जाँचें, फिर चालू करें

`dry=true` के साथ एक बार चलाएँ:

```
/system script run cf-ddns
/file print detail where name="CFDDNS/history.log"
```

अगर run कमांड `syntax error` या कोई और error दिखाए, तो स्क्रिप्ट चली ही नहीं। [समस्या निवारण](#troubleshooting) देखें।

history.log में ऐसी लाइनें होनी चाहिए:

```
2026-12-06 18:40:01 DRY A wan1.home.example.com: would create, (none) -> 203.0.113.10 (pppoe-out1)
2026-12-06 18:40:02 DRY AAAA v6.home.example.com: would update 0123abcd..., 2001:db8::1 -> 2001:db8::2 (bridge)
2026-12-06 18:40:02 SKIP A wan2.home.example.com: no usable address on pppoe-out2
```

जब नाम और IP सही दिखें:

1. `:local dry true` को `:local dry false` करें और स्क्रिप्ट अपडेट करें (चरण 4)।
2. एक बार `/system script run cf-ddns` चलाएँ। history.log में `CREATE` या `UPDATE` दिखेगा, और Cloudflare में **DNS → Records** के नीचे रिकॉर्ड दिखेंगे।
3. हर मिनट चलाने के लिए scheduler जोड़ें:

```
/system scheduler add name=cf-ddns interval=1m on-event="/system script run cf-ddns" policy=read,write,test,ftp
```

<a id="history"></a>
## history.log कैसे पढ़ें

हर लाइन का फ़ॉर्मेट: `तारीख समय ACTION TYPE नाम: विवरण`

| Action | मतलब |
|---|---|
| `CREATE` | रिकॉर्ड नहीं था, बना दिया गया |
| `UPDATE` | IP बदला, रिकॉर्ड अपडेट किया गया |
| `SKIP` | इंटरफ़ेस पर इस्तेमाल लायक address नहीं (हर बार यह शुरू होने पर एक बार लिखा जाता है) |
| `FAIL` | API कॉल या कोई और error; अगली रन में फिर कोशिश |
| `DRY` | dry-run मोड में क्या किया जाता |

<a id="troubleshooting"></a>
## समस्या निवारण

| लक्षण | क्या जाँचें |
|---|---|
| रन के बाद history.log में कुछ नहीं | टर्मिनल में `/system script run cf-ddns` चलाएँ और दिखने वाला error पढ़ें। RouterOS वर्ज़न (7.13+) जाँचें |
| `token file CFDDNS/token.txt not found` | फ़ाइल और फ़ोल्डर के नाम case sensitive हैं। `/file print` से जाँचें |
| `lookup failed` या `status 400/403` | टोकन ग़लत है, expire हो गया है, या उसे इस zone को edit करने की अनुमति नहीं। Zone ID भी जाँचें |
| `SKIP ... no usable address` | इंटरफ़ेस का नाम ग़लत है, इंटरफ़ेस बंद है, या (A रिकॉर्ड के लिए) address private/CGNAT है |
| `previous run still active` | कोई पिछली रन बीच में रुक गई थी। 5 बार skip होने के बाद lock अपने आप हट जाता है |
| पेस्ट करने के बाद टिप्पणियाँ बिगड़ी दिखें | अंग्रेज़ी `cf-ddns.rsc` इस्तेमाल करें; कोड हर भाषा में एक जैसा है |

और जानकारी:

- failure सिस्टम लॉग में भी जाते हैं: `/log print where message~"cf-ddns"`
- हर रिकॉर्ड का आख़िरी भेजा गया IP: `:global CfDdnsCache; :put $CfDdnsCache`
- अगली रन में पूरी जाँच ज़बरदस्ती करवाएँ: `:global CfDdnsCache; :set CfDdnsCache`

<a id="faq"></a>
## अक्सर पूछे जाने वाले सवाल

**क्या Cloudflare का free प्लान काफ़ी है?** हाँ।

**क्या wildcard certificate के साथ इस्तेमाल कर सकते हैं?** DNS में wildcard पूरा एक label होना चाहिए (`*.home.example.com`); `*-wan.home.example.com` मान्य नहीं है। `a-wan.home.example.com` जैसे नामों के लिए, स्क्रिप्ट जिस रिकॉर्ड को अपडेट करती है उसकी ओर CNAME बनाएँ; `*.home.example.com` certificate उन्हें कवर करता है।

**क्या यह बदलते IPv6 prefix के साथ काम करता है?** हाँ। AAAA रिकॉर्ड को उस इंटरफ़ेस पर सेट करें जिस पर आपके prefix का address है (अक्सर `bridge`)।

**क्या टोकन export या backup में दिखता है?** यह `/export` में नहीं दिखता। यह राउटर पर एक सामान्य फ़ाइल है, इसलिए जो भी राउटर की फ़ाइलें कॉपी कर सकता है (WinBox **Files**, scp) वह इसे पढ़ सकता है। राउटर की पहुँच सुरक्षित रखें।

## लाइसेंस

MIT
