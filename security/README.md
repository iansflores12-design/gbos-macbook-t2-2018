# Desbloqueo en gbOS86 (MacBook Pro 15" 2018, chip T2)

## Lo que hay

| Archivo | Qué hace |
|---|---|
| `pin.sh` | Pone, comprueba y quita un **PIN** de desbloqueo en los usuarios 0 y 10 (el mismo PIN que pide Android al arrancar) |
| `fingerprint.sh` | Sondea la **cadena de huella del T2** eslabón por eslabón; con `--full` dice el siguiente paso. No cambia nada |

## PIN: sí funciona

```sh
sh /postinstall/gbos/security/pin.sh set      # pide el PIN dos veces, sin mostrarlo
sh /postinstall/gbos/security/pin.sh verify
sh /postinstall/gbos/security/pin.sh status
sh /postinstall/gbos/security/pin.sh clear
```

- Va por `cmd lock_settings` (la misma vía que usa `hook.sh`); si la imagen solo
  trae `locksettings`, usa esa.
- El PIN **no se guarda en ningún archivo**: queda en `/data`, dentro de
  `LockSettingsService`, hasheado por el framework. `gbos.cfg` no lo toca.
- Admite de 4 a 16 dígitos, solo números; si ya hay uno, `set` lo rechaza y hay
  que hacer `clear` con el actual.
- Tambien deja `lockscreen.disabled=0` y `lock_settings set-disabled false`, para
  que el bloqueo no quede salteado.

### Ojo con `SKIP_LOGIN`

`gbos.cfg` viene con `SKIP_LOGIN=1` (stick de depuración): `hook.sh` levanta
`gbos_skip_login`, que pone `lockscreen.disabled=1` y `set-disabled true`. Eso
desactivaría el bloqueo **aunque haya PIN**, así que `pin.sh set` lo corrige
solo: deja `SKIP_LOGIN=0` en `gbos.cfg` (con copia en `gbos.cfg.bak-pin`),
para el servicio si está corriendo y vuelve a poner `lockscreen.disabled=0`.
Si querés que no lo toque: `--no-fix-skip-login` (y entonces el PIN queda de
adorno en el próximo arranque: el script te lo avisa).

Probado en seco en macOS con un `cmd` falso: `set` aplica el PIN a los usuarios
0 y 10, reescribe `SKIP_LOGIN=1` → `0`, deja el backup y sale 0; `clear` lo
quita; un PIN con letras o dos que no coinciden salen 1 sin tocar nada.

## Huella en el T2: qué es verdad hoy

Durante 2018–2025 la respuesta fue "imposible". Ya no: entre 2026-09 y 2026-12
aparecieron dos implementaciones que hablan con el **SEP** del T2 desde Linux, y
una de ellas **enrola dedos nuevos sin macOS** (crea una identidad propia del
SEP, no reutiliza las de macOS).

### La cadena real (no es un driver del sensor)

```
sensor del Touch Bar
  └→ SEP (T2, firmware firmado por Apple): pareo y comparación del dedo
      ├→ PCI 106b:1802, endpoint 7 = AKS (identidades, keybags), 10 = ACM
      └→ BridgeXPC por la red interna del T2 (cdc_ncm, ac:de:48:00:11:22)
          └→ daemon en el host: "match / no match" + enrolamiento
              └→ HAL android.hardware.biometrics.fingerprint
                  └→ BiometricPrompt del bloqueo de Android
```

El dedo nunca sale del SEP y la huella no se puede leer desde el host. **Eso no
es un obstáculo para usarla**: es el mismo modelo que macOS. Lo que hace falta
es hablarle, y eso ya está escrito y probado por terceros.

### Lo que ya comprobamos en ESTA máquina

| Eslabón | Estado en gbOS86 | Dato |
|---|---|---|
| SEP en el bus | **sí** | `0000:02:00.2 [106b:1802]`, BAR4 = buzón, **sin driver** (`logs/boot-11/power.txt`) |
| Red del T2 | **sí** | `cdc_ncm 7-1:1.0 … eth0 … ac:de:48:00:11:22` (`logs/boot-11/stage0-dmesg.txt`) |
| Firmware del T2 | **el bueno** | bridgeOS **23P6068** (`system_profiler SPiBridgeDataType`); es el build con el que se validó `identity_create_version=5` |
| Kernel | **sirve** | `6.18.21-gbos-whl`; `t2_sep_transport` pide ≥ 6.12 |
| Módulo del SEP | **falta** | no está en `modules/…/modules.order` ni en `/vendor/lib/modules` |
| HAL de huella | **falta** | `system_ext_manifest.xml` no declara `biometrics.fingerprint` |
| Autoridad en el SEP | **es de macOS** | `bioutil --count` → `User 502: 1 biometric template(s)`: el SEP ya tiene una huella de macOS y `t2touch` no la sobrescribe |

O sea: el hardware y el firmware están; faltan las **dos piezas de software**
(módulo de kernel + HAL). No es magia pendiente de un milagro.

### Ruta A — sin macOS (la que pediste)

Se crea una **identidad propia del SEP** desde Linux/gbOS: plantilla, keybag y
autorización quedan en la instalación, y después macOS no hace falta nunca más.

- Cómo: `t2touch` (macintog, GPL-2.0), `./install-omarchy.sh` con el camino
  nativo (`t2-native-first-run.service` → `t2-touchid-enroll`). Validado en
  `MacBookPro16,1` con bridgeOS **23P6068** (el de esta Mac).
- Requisitos: módulo compilado con DKMS contra el kernel que corre, `applesmc`
  publicando el estado de arranque del SEP, y sesión local del usuario.
- **Requisito duro:** el SEP tiene que estar **sin autoridad previa**. Con
  huellas de macOS ya enroladas, el instalador se niega (falla cerrado, no
  borra nada): "creates authority only on blank state… refuses to overwrite an
  existing Apple authority".
- Riesgo documentado por el propio proyecto: en su Mac de prueba, después de
  correr `t2touch` desde Linux, **macOS borró las huellas de la cuenta y
  reemplazó el keybag y el login keychain** (el keychain viejo dejó de abrirse).
  Por eso el instalador aborta si ve APFS/HFS+, y por eso esto **no** se debe
  hacer a ciegas en un Mac que también arranca macOS.

### Ruta B — conservando el estado de macOS

Modo compatibilidad: se importa el **keybag exportado de macOS** y se desbloquea
con la contraseña de macOS una vez por arranque eléctrico del T2 (un reinicio de
Linux no apaga el T2; un corte de luz o un pánico sí).

- Herramientas: `t2touch` en modo compatibilidad, `jmurth1234/t2-touchid-linux`
  (BridgeXPC + `t2-touchid-enroll`, keybag de macOS) o KaiT2EN (`t2-touchid` de
  la wiki t2linux, solo verificación, nada de enrolar).
- Ventaja: no toca la autoridad de macOS. Desventaja: depende de un keybag y una
  contraseña de macOS → exactamente lo que querías evitar.

### Ruta C — el "exploit" del SEP: existe, pero no sirve

`blackbird` (SEPROM, en `pongoOS`/checkra1n) da ejecución de código sin firma en
el SEP de A10/T2. Es real. Pero:

- exige entrar por **DFU** con `checkm8`/pongoOS y la seguridad de arranque
  abierta: se pierde el arranque seguro y, con él, FileVault y el keychain;
- **no existe ninguna implementación de BiometricKit** sobre blackbird: habría
  que escribir el driver del sensor y el motor de huella desde cero, dentro de
  un SEP con el que Apple no colabora;
- cualquier error deja el T2 en un estado del que solo se sale con otra Mac y
  `Apple Configurator` (y puede llevarse macOS por delante).

Conclusión honesta: **no es un workaround, es un proyecto de investigación de
años**. La ruta A es la que no depende de macOS.

### Lo que falta para que la huella funcione en gbOS (y no en Linux)

1. **Módulo `t2_sep_transport`** para `6.18.21-gbos-whl`: `t2_sep_transport.c`
   es out-of-tree y necesita los headers del kernel gbOS
   (`/lib/modules/$(uname -r)/build`, el árbol que arma `kernel/configure_whl.py`).
   El SEP ya está en el bus y sin driver: solo hay que engancharle uno.
2. **BridgeXPC**: la red del T2 ya levanta (`eth0`), así que el camino existe;
   el daemon necesita su IPv6 link-local y hablar el protocolo de BiometricKit.
3. **HAL `android.hardware.biometrics.fingerprint`**: no existe en la imagen.
   Es el eslabón puramente Android: un servicio AIDL que recibe
   `authenticate/enroll`, llama al daemon y devuelve `acquired/auth` con su
   `HardwareAuthToken`. gbOS ya trae keymaster/Trusty, así que el token se puede
   firmar ahí; si no, el bloqueo no lo acepta.
4. **Declaración y SELinux**: entrada en el manifest de vendor (+
   `system_ext_manifest.xml` si va en system_ext), `ro.hardware.fingerprint` y
   la política del dominio del servicio.

Ninguno de los cuatro es imposible; los cuatro juntos son un trabajo de varias
sesiones y **no se pueden probar sin arrancar gbOS en la Mac**.

## Cómo se usa el sondeo

```sh
sh /postinstall/gbos/security/fingerprint.sh          # resumen
sh /postinstall/gbos/security/fingerprint.sh --full    # + siguiente paso
```

Sale 0 solo si el bloqueo puede pedir huella ahora. Si no, lista qué falta
(kernel, red, HAL) en vez de decir "imposible".

## Orden recomendado (sin romper nada)

1. **Hoy**: `pin.sh set`. Es el desbloqueo que funciona y no depende de nada.
2. **Cuando haya headers del kernel gbOS**: compilar `t2_sep_transport`,
   cargarlo y verificar que aparece `/dev/t2-aks` (este paso no enrola ni borra
   nada).
3. **Recién después**: decidir ruta A o B. Si es A, hacer antes una copia del
   login keychain de macOS y asumir que Touch ID de macOS se pierde.
4. **Al final**: el HAL, que es lo único que Android necesita para mostrar la
   huella en Ajustes.

## Fuentes

- `wiki.t2linux.org/guides/touchid` — limitaciones del camino clásico (solo dedos
  de macOS) y `t2-ubuntu-repo`.
- `wiki.t2linux.org/state` — SEP: 🟡 parcial, solo dedos enrolados en macOS;
  apunta al daemon de KaiT2EN.
- `kait2en.org/documentation.html` — el SEP compara y manda su veredicto; el
  keybag biométrico necesita la contraseña de macOS una vez por encendido del T2.
- `github.com/macintog/t2touch` — `fprintd` sobre AKS/ACM + BridgeXPC; **crea
  autoridad propia desde cero** (identity create v4/v5), aviso de keychain y
  comprobación de APFS antes de tocar nada.
- `github.com/jmurth1234/t2-touchid-linux` — BridgeXPC directo, `t2-touchid-enroll`,
  keybag exportado de macOS, `s2idle` obligatorio.
- `github.com/macintog/t2-platform-research` — `docs/sep/services-and-mailboxes.md`:
  PCI `106b:1802`, buzón en BAR4, endpoint 7 = AKS, 10 = ACM; `linux-integration.md`.
- `theapplewiki.com/wiki/Blackbird_Exploit` — SEPROM exploit en A10/T2 vía
  checkm8/pongoOS (por qué no es una vía práctica).
