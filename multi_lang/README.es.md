# RouterOS Cloudflare DDNS

[English](../README.md) | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-TW.md) | [日本語](README.ja.md) | [हिन्दी](README.hi.md) | **Español** | [العربية](README.ar.md) | [Français](README.fr.md)

Script de DDNS de Cloudflare para MikroTik RouterOS 7. **Un script y una tabla mantienen al día muchos registros DNS para muchas interfaces**, por ejemplo dos líneas PPPoE y una LAN IPv6.

- No hace falta buscar IDs de registro: los registros se buscan por nombre y se crean si no existen
- Registros A (IPv4) y AAAA (IPv6); un mismo nombre puede tener ambos
- Llama a la API de Cloudflare solo cuando cambia una IP, y vuelve a comprobar cada 6 horas por defecto
- El token de la API está en un archivo aparte en el router, nunca en el script, en `/export` ni en Git
- Cada creación, actualización, omisión y fallo se anota en `CFDDNS/history.log`
- Requiere **RouterOS 7.13 o posterior**

## Contenido

- [Cómo funciona](#how)
- [Archivos](#files)
- [Paso 1: Configurar Cloudflare](#step1)
- [Paso 2: Poner el token en el router](#step2)
- [Paso 3: Editar la configuración del script](#step3)
- [Paso 4: Instalar el script](#step4)
- [Paso 5: Probar en modo dry-run y activar](#step5)
- [Cómo leer history.log](#history)
- [Solución de problemas](#troubleshooting)
- [Preguntas frecuentes](#faq)

<a id="how"></a>
## Cómo funciona

Tu proveedor asigna al router una IP pública que puede cambiar en cualquier momento. El DDNS (DNS dinámico) hace que un nombre de dominio, como `home.example.com`, apunte siempre a la IP actual. Cada minuto el script lee la dirección de cada interfaz de su tabla y, si cambió, pide a Cloudflare que actualice el registro DNS correspondiente.

<a id="files"></a>
## Archivos

| Archivo | Qué es |
|---|---|
| [`cf-ddns.es.rsc`](cf-ddns.es.rsc) | El script, con comentarios en español. La configuración está al principio |
| [`../cf-ddns.rsc`](../cf-ddns.rsc) | Versión con comentarios en inglés. El código es idéntico en todos los idiomas; solo cambian los comentarios |
| [`../CHANGELOG.md`](../CHANGELOG.md) | Historial de cambios |

En el router, el script usa una carpeta llamada `CFDDNS/`:

| Archivo en el router | Contenido | Lo crea |
|---|---|---|
| `CFDDNS/cf-ddns.rsc` | El archivo del script subido (se puede borrar tras instalar) | Tú |
| `CFDDNS/token.txt` | Tu token de la API de Cloudflare | Tú |
| `CFDDNS/history.log` | Historial de ejecuciones, últimos ~16 KB | El script |

<a id="step1"></a>
## Paso 1: Configurar Cloudflare

Si tu dominio ya está en Cloudflare, salta 1.1 y 1.2.

### 1.1 Crear una cuenta y añadir tu dominio

1. Regístrate en <https://dash.cloudflare.com/sign-up> y verifica tu correo.
2. En el panel, haz clic en **Add a domain** (también puede aparecer como **Add site**), escribe tu dominio (por ejemplo `example.com`) y continúa.
3. Elige el plan **Free** (gratuito).
4. Cloudflare analiza tus registros DNS actuales. Revisa la lista y continúa.

### 1.2 Apuntar tu dominio a los servidores de nombres de Cloudflare

1. Cloudflare muestra dos servidores de nombres, por ejemplo `ada.ns.cloudflare.com` y `bob.ns.cloudflare.com`.
2. Entra donde compraste el dominio (tu registrador, como Namecheap, GoDaddy o DonDominio). Busca la opción de servidores de nombres (DNS) del dominio y sustituye los actuales por los dos de Cloudflare.
3. Vuelve a Cloudflare y haz clic en **Check nameservers**. Puede tardar desde unos minutos hasta 24 horas. Cuando termine, el dominio aparecerá como **Active** y Cloudflare te enviará un correo.

### 1.3 Encontrar tu Zone ID

1. En el panel, haz clic en tu dominio.
2. En la página **Overview** (Información general), baja un poco. En la columna derecha, la sección **API** muestra el **Zone ID**. Haz clic para copiarlo.

El Zone ID no es secreto. No necesitas el Account ID que aparece al lado.

### 1.4 Crear un token de la API

1. Haz clic en el icono de perfil (arriba a la derecha) → **My Profile** → **API Tokens**, o abre <https://dash.cloudflare.com/profile/api-tokens>.
2. Haz clic en **Create Token**.
3. Junto a **Edit zone DNS**, haz clic en **Use template**.
4. En **Zone Resources**, elige `Include` → `Specific zone` → tu dominio. No elijas "All zones": si el token se filtra, solo se verá afectado este dominio.
5. Haz clic en **Continue to summary** → **Create Token**.
6. **Copia el token ahora.** Cloudflare solo lo muestra una vez. Si lo pierdes, crea otro.

Trata el token como una contraseña: quien lo tenga puede cambiar el DNS de este dominio.

### 1.5 Elegir tus nombres DNS

Elige un nombre para cada interfaz, por ejemplo:

| Nombre | Tipo | Interfaz |
|---|---|---|
| `wan1.home.example.com` | A | `pppoe-out1` |
| `wan2.home.example.com` | A | `pppoe-out2` |
| `v6.home.example.com` | AAAA | `bridge` |

No necesitas crear estos registros en Cloudflare. El script los crea en su primera ejecución real.

<a id="step2"></a>
## Paso 2: Poner el token en el router

### Formato de token.txt

El archivo contiene **solo el token, en una línea**: sin comillas, sin `token=`, nada más.

```
AbCdEf0123456789-example-token-not-real
```

Al leer el archivo se eliminan espacios y saltos de línea, así que un salto de línea final no importa.

### Método A: subir el archivo (recomendado)

Así el token no queda en el historial de la terminal.

1. En tu ordenador, crea un archivo de texto llamado `token.txt` y pega el token.
2. Súbelo al router de una de estas formas:
   - **WinBox o WebFig**: abre **Files**, crea una carpeta llamada `CFDDNS` (si no existe), entra y sube `token.txt` (en WinBox puedes arrastrar y soltar).
   - **scp**: `scp token.txt admin@<IP del router>:CFDDNS/token.txt`
3. Borra `token.txt` de tu ordenador.

### Método B: escribirlo en la terminal del router

En WinBox, haz clic en **New Terminal** y ejecuta:

```
/file add name=CFDDNS type=directory
/file add name=CFDDNS/token.txt contents="TU_TOKEN"
/console clear-history
```

La última línea borra el historial de la terminal para que el token no se pueda recuperar con la flecha arriba.

> No subas nunca `token.txt` a Git. El `.gitignore` de este repositorio ya lo ignora.

<a id="step3"></a>
## Paso 3: Editar la configuración del script

Descarga [`cf-ddns.es.rsc`](cf-ddns.es.rsc) (en GitHub, abre el archivo y haz clic en **Download raw file**) y **cámbiale el nombre a `cf-ddns.rsc`**. Ábrelo con un editor de texto y cambia solo el bloque entre `===== Configuración =====` y `===== Fin de la configuración =====`:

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

| Ajuste | Significado |
|---|---|
| `zone` | Tu Zone ID del paso 1.3 |
| `dir` | La carpeta en el router. Normalmente no se cambia |
| `ttl` | TTL en segundos de los registros creados o actualizados |
| `dry` | `true`: solo escribe en history.log lo que haría, sin cambiar Cloudflare. Déjalo en `true` la primera vez |
| `recheckRuns` | Cada cuántas ejecuciones se vuelve a comprobar con Cloudflare. Con un programador de 1 minuto, 360 = 6 horas |

Cada línea de `records` es un registro DNS. Para añadir una interfaz, añade una línea. Todas las líneas terminan en `;` excepto la última.

| Campo | Obligatorio | Significado |
|---|---|---|
| `name` | Sí | Nombre de dominio completo. Admite comodines, por ejemplo `*.home.example.com` |
| `type` | Sí | `A` (IPv4) o `AAAA` (IPv6) |
| `iface` | Sí | La interfaz de la que se lee la dirección, por ejemplo `pppoe-out1` o `bridge` |
| `private` | No | `true` permite direcciones privadas/CGNAT (10/8, 172.16/12, 192.168/16, 100.64/10). Por defecto se omiten |

**Cómo ver los nombres de interfaz:** en WinBox abre **IP → Addresses** (IPv4) o **IPv6 → Addresses** (IPv6). La columna **Interface** muestra el nombre que hay que usar. En la terminal: `/ip address print` o `/ipv6 address print`.

Notas:

- Los registros A usan la primera IPv4 válida de la interfaz. Los AAAA usan la primera IPv6 global y no obsoleta (se omiten `fe80::` y `fc00::/7`).
- A los registros existentes solo se les cambia la IP y el TTL; su ajuste de proxy de Cloudflare (nube naranja) no se toca. Los registros nuevos se crean solo como DNS.
- Un registro por nombre y tipo.
- Muchos nombres con la misma IP: deja que el script actualice un solo registro y, en Cloudflare, añade los demás nombres como registros **CNAME** que apunten a él. Cuando cambie la IP, el script hará una sola llamada a la API.

<a id="step4"></a>
## Paso 4: Instalar el script

1. Comprueba tu versión de RouterOS: en WinBox **System → Resources**, o `/system resource print`. Debe ser 7.13 o posterior.
2. Sube tu `cf-ddns.rsc` editado a la carpeta `CFDDNS/` del router (igual que el token en el paso 2).
3. En la terminal, ejecuta:

```
/system script add name=cf-ddns policy=read,write,test,ftp source=[/file get CFDDNS/cf-ddns.rsc contents]
```

Para actualizar el script más adelante, sube el archivo nuevo y ejecuta:

```
/system script set cf-ddns source=[/file get CFDDNS/cf-ddns.rsc contents]
```

Sin subir archivos: en WinBox abre **System → Scripts**, haz clic en **+**, ponle el nombre `cf-ddns`, marca **read**, **write**, **test** y **ftp**, pega todo el archivo en **Source** y haz clic en **OK**.

<a id="step5"></a>
## Paso 5: Probar en modo dry-run y activar

Ejecútalo una vez con `dry=true`:

```
/system script run cf-ddns
/file print detail where name="CFDDNS/history.log"
```

Si el comando muestra `syntax error` u otro error, el script no se ejecutó. Consulta [Solución de problemas](#troubleshooting).

history.log debería contener líneas como:

```
2026-12-06 18:40:01 DRY A wan1.home.example.com: would create, (none) -> 203.0.113.10 (pppoe-out1)
2026-12-06 18:40:02 DRY AAAA v6.home.example.com: would update 0123abcd..., 2001:db8::1 -> 2001:db8::2 (bridge)
2026-12-06 18:40:02 SKIP A wan2.home.example.com: no usable address on pppoe-out2
```

Cuando los nombres y las IP sean correctos:

1. Cambia `:local dry true` por `:local dry false` y actualiza el script (paso 4).
2. Ejecuta `/system script run cf-ddns` una vez. history.log mostrará `CREATE` o `UPDATE`, y los registros aparecerán en **DNS → Records** en Cloudflare.
3. Añade un programador para que se ejecute cada minuto:

```
/system scheduler add name=cf-ddns interval=1m on-event="/system script run cf-ddns" policy=read,write,test,ftp
```

<a id="history"></a>
## Cómo leer history.log

Cada línea es: `fecha hora ACCIÓN TIPO nombre: detalles`

| Acción | Significado |
|---|---|
| `CREATE` | El registro no existía y se creó |
| `UPDATE` | La IP cambió y se actualizó el registro |
| `SKIP` | No hay dirección utilizable en la interfaz (se anota una vez cada vez que empieza a ocurrir) |
| `FAIL` | Error de la API u otro error; se reintenta en la siguiente ejecución |
| `DRY` | Lo que se haría, en modo dry-run |

<a id="troubleshooting"></a>
## Solución de problemas

| Síntoma | Qué revisar |
|---|---|
| Nada en history.log tras ejecutar | Ejecuta `/system script run cf-ddns` en la terminal y lee el error que muestra. Comprueba la versión de RouterOS (7.13+) |
| `token file CFDDNS/token.txt not found` | Los nombres de archivo y carpeta distinguen mayúsculas y minúsculas. Compruébalo con `/file print` |
| `lookup failed` o `status 400/403` | El token es incorrecto, ha caducado o no puede editar esta zona. Revisa también el Zone ID |
| `SKIP ... no usable address` | Nombre de interfaz incorrecto, interfaz caída o (en registros A) dirección privada/CGNAT |
| `previous run still active` | Una ejecución anterior se interrumpió. El bloqueo se libera solo tras 5 ejecuciones omitidas |
| Los comentarios salen ilegibles al pegarlos | Usa el `cf-ddns.rsc` en inglés; el código es el mismo en todos los idiomas |

Más detalles:

- Los fallos también van al registro del sistema: `/log print where message~"cf-ddns"`
- Última IP enviada para cada registro: `:global CfDdnsCache; :put $CfDdnsCache`
- Forzar una comprobación completa en la próxima ejecución: `:global CfDdnsCache; :set CfDdnsCache`

<a id="faq"></a>
## Preguntas frecuentes

**¿Basta con el plan gratuito de Cloudflare?** Sí.

**¿Puedo usarlo con un certificado comodín?** En DNS, el comodín debe ser una etiqueta completa (`*.home.example.com`); `*-wan.home.example.com` no es válido. Para nombres como `a-wan.home.example.com`, crea CNAME que apunten a un registro que actualice el script; un certificado `*.home.example.com` los cubre.

**¿Funciona con un prefijo IPv6 dinámico?** Sí. Apunta un registro AAAA a la interfaz que tiene la dirección de tu prefijo (a menudo `bridge`).

**¿Aparece el token en exportaciones o copias de seguridad?** No aparece en la salida de `/export`. Es un archivo normal del router, así que cualquiera que pueda copiar los archivos del router (WinBox **Files**, scp) puede leerlo. Protege bien el acceso al router.

## Licencia

MIT
