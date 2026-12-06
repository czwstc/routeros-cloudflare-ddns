<div dir="rtl">

# RouterOS Cloudflare DDNS

[English](../README.md) | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-TW.md) | [日本語](README.ja.md) | [हिन्दी](README.hi.md) | [Español](README.es.md) | **العربية** | [Français](README.fr.md)

سكربت DDNS من Cloudflare لأجهزة MikroTik RouterOS 7. **سكربت واحد وجدول واحد يحافظان على تحديث عدة سجلات DNS لعدة واجهات**، مثل خطي PPPoE وشبكة محلية IPv6.

- لا حاجة للبحث عن معرّفات السجلات: يُبحث عن السجل بالاسم، ويُنشأ إذا لم يكن موجودًا
- سجلات A (IPv4) وAAAA (IPv6)؛ يمكن أن يكون للاسم نفسه النوعان
- لا يستدعي Cloudflare API إلا عند تغيّر عنوان IP، ويعيد التحقق كل 6 ساعات افتراضيًا
- رمز API محفوظ في ملف مستقل على الراوتر، وليس في السكربت ولا في `/export` ولا في Git
- كل إنشاء وتحديث وتخطٍّ وفشل يُكتب في `CFDDNS/history.log`
- يحتاج إلى **RouterOS 7.13 أو أحدث**

## المحتويات

- [كيف يعمل](#how)
- [الملفات](#files)
- [الخطوة 1: إعداد Cloudflare](#step1)
- [الخطوة 2: وضع الرمز على الراوتر](#step2)
- [الخطوة 3: تعديل إعدادات السكربت](#step3)
- [الخطوة 4: تثبيت السكربت](#step4)
- [الخطوة 5: الاختبار بوضع dry-run ثم التشغيل الفعلي](#step5)
- [قراءة history.log](#history)
- [حل المشكلات](#troubleshooting)
- [أسئلة شائعة](#faq)

<a id="how"></a>
## كيف يعمل

يعطي مزوّد الإنترنت الراوتر عنوان IP عامًا قد يتغير في أي وقت. خدمة DDNS (نظام أسماء النطاقات الديناميكي) تجعل اسم نطاق مثل `home.example.com` يشير دائمًا إلى العنوان الحالي. كل دقيقة يقرأ السكربت عنوان كل واجهة في جدوله، وإذا تغيّر العنوان يطلب من Cloudflare تحديث سجل DNS المقابل.

<a id="files"></a>
## الملفات

| الملف | ما هو |
|---|---|
| [`cf-ddns.ar.rsc`](cf-ddns.ar.rsc) | السكربت مع تعليقات بالعربية. الإعدادات في بداية الملف |
| [`../cf-ddns.rsc`](../cf-ddns.rsc) | النسخة ذات التعليقات الإنجليزية. الكود متطابق في كل اللغات؛ التعليقات فقط مختلفة |
| [`../CHANGELOG.md`](../CHANGELOG.md) | سجل التغييرات |

على الراوتر، يستخدم السكربت مجلدًا اسمه `CFDDNS/`:

| الملف على الراوتر | المحتوى | من ينشئه |
|---|---|---|
| `CFDDNS/cf-ddns.rsc` | ملف السكربت المرفوع (يمكن حذفه بعد التثبيت) | أنت |
| `CFDDNS/token.txt` | رمز Cloudflare API الخاص بك | أنت |
| `CFDDNS/history.log` | سجل التشغيل، آخر 16 KB تقريبًا | السكربت |

<a id="step1"></a>
## الخطوة 1: إعداد Cloudflare

إذا كان نطاقك موجودًا على Cloudflare بالفعل، تخطَّ 1.1 و1.2.

### 1.1 إنشاء حساب وإضافة النطاق

1. سجّل في <https://dash.cloudflare.com/sign-up> وأكّد بريدك الإلكتروني.
2. في لوحة التحكم، اضغط **Add a domain** (أو **Add site**)، واكتب نطاقك (مثل `example.com`) ثم تابع.
3. اختر الخطة **Free** (المجانية).
4. يفحص Cloudflare سجلات DNS الحالية. راجع القائمة ثم تابع.

### 1.2 توجيه النطاق إلى خوادم أسماء Cloudflare

1. يعرض Cloudflare خادمي أسماء، مثل `ada.ns.cloudflare.com` و`bob.ns.cloudflare.com`.
2. سجّل الدخول إلى المكان الذي اشتريت منه النطاق (المسجِّل، مثل GoDaddy أو Namecheap). ابحث عن إعداد خوادم الأسماء (Nameservers) للنطاق، واستبدل الخوادم الحالية بالخادمين اللذين أعطاك إياهما Cloudflare.
3. ارجع إلى Cloudflare واضغط **Check nameservers**. قد يستغرق ذلك من دقائق إلى 24 ساعة. بعد الاكتمال تظهر حالة النطاق **Active** ويرسل لك Cloudflare رسالة بريد.

### 1.3 العثور على Zone ID

1. في لوحة التحكم، اضغط على نطاقك.
2. في صفحة **Overview**، انزل قليلًا. في العمود الجانبي يوجد قسم **API** وفيه **Zone ID**. اضغط عليه لنسخه.

‏Zone ID ليس سرًّا. لا تحتاج إلى Account ID الظاهر بجانبه.

### 1.4 إنشاء رمز API

1. اضغط على أيقونة الحساب (أعلى الصفحة) ← **My Profile** ← **API Tokens**، أو افتح <https://dash.cloudflare.com/profile/api-tokens>.
2. اضغط **Create Token**.
3. بجانب **Edit zone DNS**، اضغط **Use template**.
4. في **Zone Resources** اختر `Include` ← `Specific zone` ← نطاقك. لا تختر "All zones": إذا تسرّب الرمز يتأثر هذا النطاق فقط.
5. اضغط **Continue to summary** ← **Create Token**.
6. **انسخ الرمز الآن.** يعرضه Cloudflare مرة واحدة فقط. إذا فقدته أنشئ رمزًا جديدًا.

تعامل مع الرمز ككلمة مرور: من يملكه يستطيع تغيير DNS لهذا النطاق.

### 1.5 اختيار أسماء DNS

اختر اسمًا لكل واجهة، مثلًا:

| الاسم | النوع | الواجهة |
|---|---|---|
| `wan1.home.example.com` | A | `pppoe-out1` |
| `wan2.home.example.com` | A | `pppoe-out2` |
| `v6.home.example.com` | AAAA | `bridge` |

لا داعي لإنشاء هذه السجلات في Cloudflare مسبقًا؛ ينشئها السكربت في أول تشغيل فعلي.

<a id="step2"></a>
## الخطوة 2: وضع الرمز على الراوتر

### صيغة token.txt

يحتوي الملف على **الرمز فقط، في سطر واحد**: بلا علامات اقتباس، وبلا `token=`، ولا شيء آخر.

</div>

```
AbCdEf0123456789-example-token-not-real
```

<div dir="rtl">

تُحذف المسافات وفواصل الأسطر عند القراءة، لذلك لا مشكلة في وجود سطر جديد في النهاية.

### الطريقة A: رفع الملف (موصى بها)

بهذه الطريقة لا يبقى الرمز في سجل أوامر الطرفية.

1. على حاسوبك، أنشئ ملفًا نصيًا اسمه `token.txt` والصق فيه الرمز.
2. ارفعه إلى الراوتر بإحدى الطريقتين:
   - **WinBox أو WebFig**: افتح **Files**، وأنشئ مجلدًا اسمه `CFDDNS` (إن لم يكن موجودًا)، وادخل إليه وارفع `token.txt` (السحب والإفلات يعمل في WinBox).
   - **scp**: `scp token.txt admin@<IP الراوتر>:CFDDNS/token.txt`
3. احذف `token.txt` من حاسوبك.

### الطريقة B: كتابته في طرفية الراوتر

في WinBox اضغط **New Terminal** ثم نفّذ:

</div>

```
/file add name=CFDDNS type=directory
/file add name=CFDDNS/token.txt contents="YOUR_TOKEN"
/console clear-history
```

<div dir="rtl">

السطر الأخير يمسح سجل الطرفية حتى لا يمكن استرجاع الرمز بالسهم العلوي.

> لا ترفع `token.txt` إلى Git أبدًا. ملف `.gitignore` في هذا المستودع يتجاهله بالفعل.

<a id="step3"></a>
## الخطوة 3: تعديل إعدادات السكربت

نزّل [`cf-ddns.ar.rsc`](cf-ddns.ar.rsc) (في GitHub افتح الملف واضغط **Download raw file**) و**غيّر اسمه إلى `cf-ddns.rsc`**. افتحه في محرر نصوص وعدّل فقط الجزء بين `===== الإعدادات =====` و`===== نهاية الإعدادات =====`:

</div>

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

<div dir="rtl">

| الإعداد | المعنى |
|---|---|
| `zone` | ‏Zone ID من الخطوة 1.3 |
| `dir` | المجلد على الراوتر. اتركه كما هو عادةً |
| `ttl` | قيمة TTL بالثواني للسجلات المنشأة أو المحدّثة |
| `dry` | ‏`true`: يكتب فقط في history.log ما كان سيفعله، دون تغيير Cloudflare. اتركه `true` في أول تشغيل |
| `recheckRuns` | يعيد التحقق مع Cloudflare كل هذا العدد من مرات التشغيل. مع مجدول كل دقيقة، 360 = 6 ساعات |

كل سطر في `records` هو سجل DNS واحد. لإضافة واجهة أضف سطرًا. كل سطر ينتهي بـ `;` ما عدا الأخير.

| الحقل | إلزامي | المعنى |
|---|---|---|
| `name` | نعم | اسم النطاق الكامل. يدعم أحرف البدل، مثل `*.home.example.com` |
| `type` | نعم | ‏`A` (IPv4) أو `AAAA` (IPv6) |
| `iface` | نعم | الواجهة التي يُقرأ منها العنوان، مثل `pppoe-out1` أو `bridge` |
| `private` | لا | ‏`true` يسمح بالعناوين الخاصة وعناوين CGNAT (10/8 و172.16/12 و192.168/16 و100.64/10). يتم تخطيها افتراضيًا |

**معرفة أسماء الواجهات:** في WinBox افتح **IP → Addresses** (لـ IPv4) أو **IPv6 → Addresses** (لـ IPv6). العمود **Interface** يعرض الاسم المطلوب. في الطرفية: `/ip address print` أو `/ipv6 address print`.

ملاحظات:

- سجلات A تأخذ أول عنوان IPv4 صالح على الواجهة. سجلات AAAA تأخذ أول عنوان IPv6 عام وغير منتهي الصلاحية (يتم تخطي `fe80::` و`fc00::/7`).
- في السجلات الموجودة يتغير فقط عنوان IP وقيمة TTL؛ إعداد بروكسي Cloudflare (السحابة البرتقالية) لا يُمس. السجلات الجديدة تُنشأ كـ DNS فقط.
- سجل واحد لكل اسم ونوع.
- عدة أسماء على عنوان IP واحد: اجعل السكربت يحدّث سجلًا واحدًا، وفي Cloudflare أضف الأسماء الأخرى كسجلات **CNAME** تشير إليه. عند تغيّر العنوان يقوم السكربت باستدعاء API واحد فقط.

<a id="step4"></a>
## الخطوة 4: تثبيت السكربت

1. تحقق من إصدار RouterOS: في WinBox **System → Resources**، أو `/system resource print`. يجب أن يكون 7.13 أو أحدث.
2. ارفع ملف `cf-ddns.rsc` المعدَّل إلى مجلد `CFDDNS/` على الراوتر (بالطريقة نفسها التي رفعت بها الرمز في الخطوة 2).
3. في الطرفية، نفّذ:

</div>

```
/system script add name=cf-ddns policy=read,write,test,ftp source=[/file get CFDDNS/cf-ddns.rsc contents]
```

<div dir="rtl">

لتحديث السكربت لاحقًا، ارفع الملف الجديد ثم نفّذ:

</div>

```
/system script set cf-ddns source=[/file get CFDDNS/cf-ddns.rsc contents]
```

<div dir="rtl">

بدون رفع ملف: في WinBox افتح **System → Scripts**، واضغط **+**، وسمّه `cf-ddns`، وفعّل **read** و**write** و**test** و**ftp**، والصق الملف كاملًا في **Source** ثم اضغط **OK**.

<a id="step5"></a>
## الخطوة 5: الاختبار بوضع dry-run ثم التشغيل الفعلي

شغّله مرة واحدة مع `dry=true`:

</div>

```
/system script run cf-ddns
/file print detail where name="CFDDNS/history.log"
```

<div dir="rtl">

إذا أظهر أمر التشغيل `syntax error` أو أي خطأ آخر، فالسكربت لم يعمل. راجع [حل المشكلات](#troubleshooting).

يجب أن يحتوي history.log على أسطر مثل:

</div>

```
2026-12-06 18:40:01 DRY A wan1.home.example.com: would create, (none) -> 203.0.113.10 (pppoe-out1)
2026-12-06 18:40:02 DRY AAAA v6.home.example.com: would update 0123abcd..., 2001:db8::1 -> 2001:db8::2 (bridge)
2026-12-06 18:40:02 SKIP A wan2.home.example.com: no usable address on pppoe-out2
```

<div dir="rtl">

عندما تكون الأسماء والعناوين صحيحة:

1. غيّر `:local dry true` إلى `:local dry false` وحدّث السكربت (الخطوة 4).
2. شغّل `/system script run cf-ddns` مرة واحدة. سيظهر في history.log ‏`CREATE` أو `UPDATE`، وستظهر السجلات في **DNS → Records** في Cloudflare.
3. أضف مجدولًا لتشغيله كل دقيقة:

</div>

```
/system scheduler add name=cf-ddns interval=1m on-event="/system script run cf-ddns" policy=read,write,test,ftp
```

<div dir="rtl">

<a id="history"></a>
## قراءة history.log

صيغة كل سطر: `التاريخ الوقت الإجراء النوع الاسم: التفاصيل`

| الإجراء | المعنى |
|---|---|
| `CREATE` | لم يكن السجل موجودًا فأُنشئ |
| `UPDATE` | تغيّر عنوان IP فحُدِّث السجل |
| `SKIP` | لا يوجد عنوان صالح على الواجهة (يُسجَّل مرة واحدة كلما بدأ ذلك) |
| `FAIL` | خطأ في استدعاء API أو غيره؛ تُعاد المحاولة في التشغيل التالي |
| `DRY` | ما كان سيحدث، في وضع dry-run |

<a id="troubleshooting"></a>
## حل المشكلات

| العَرَض | ما يجب فحصه |
|---|---|
| لا شيء في history.log بعد التشغيل | نفّذ `/system script run cf-ddns` في الطرفية واقرأ الخطأ الظاهر. تحقق من إصدار RouterOS ‏(7.13+) |
| `token file CFDDNS/token.txt not found` | أسماء الملفات والمجلدات حساسة لحالة الأحرف. تحقق باستخدام `/file print` |
| `lookup failed` أو `status 400/403` | الرمز خاطئ أو منتهي الصلاحية أو ليس لديه صلاحية تعديل هذا النطاق. تحقق أيضًا من Zone ID |
| `SKIP ... no usable address` | اسم الواجهة خاطئ، أو الواجهة غير متصلة، أو (لسجلات A) العنوان خاص/CGNAT |
| `previous run still active` | توقف تشغيل سابق قبل اكتماله. يُزال القفل تلقائيًا بعد 5 مرات تخطٍّ |
| التعليقات تظهر مشوّهة بعد اللصق | استخدم `cf-ddns.rsc` الإنجليزي؛ الكود نفسه في كل اللغات |

مزيد من التفاصيل:

- الأخطاء تُكتب أيضًا في سجل النظام: `/log print where message~"cf-ddns"`
- آخر عنوان IP أُرسل لكل سجل: `:global CfDdnsCache; :put $CfDdnsCache`
- فرض تحقق كامل في التشغيل التالي: `:global CfDdnsCache; :set CfDdnsCache`

<a id="faq"></a>
## أسئلة شائعة

**هل تكفي خطة Cloudflare المجانية؟** نعم.

**هل يمكن استخدامه مع شهادة wildcard؟** في DNS يجب أن يكون حرف البدل تسمية كاملة (`*.home.example.com`)؛ الصيغة `*-wan.home.example.com` غير صالحة. لأسماء مثل `a-wan.home.example.com`، أنشئ سجلات CNAME تشير إلى سجل يحدّثه السكربت؛ وشهادة `*.home.example.com` تغطيها.

**هل يعمل مع بادئة IPv6 متغيرة؟** نعم. اجعل سجل AAAA يشير إلى الواجهة التي تحمل عنوانًا من البادئة (غالبًا `bridge`).

**هل يظهر الرمز في التصدير أو النسخ الاحتياطي؟** لا يظهر في ناتج `/export`. لكنه ملف عادي على الراوتر، فأي شخص يستطيع نسخ ملفات الراوتر (WinBox **Files** أو scp) يمكنه قراءته. احمِ الوصول إلى الراوتر جيدًا.

## الترخيص

MIT

</div>
