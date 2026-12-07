# gbOS86 — estado para armar el instalable final

Guardado el 2026-12-07. Todo esto vive en la partición FAT `GBOSSYS`
(`disk0s3`, 8.6 GB) del MacBookPro15,1; el stick `GBOS` es la fuente de
`drivers.sh` y de los scripts.

## 1. Lo que ya está corregido en la instalación

| Tema | Estado | Dónde |
|---|---|---|
| Driver Wi-Fi BCM4364 (`14e4:4464`) | `brcmfmac` + `brcmfmac_wcc/cyw/bca` cargan; firmware `BCM4364/3 … FWID 01-47278712`, NVRAM/CLM/txcap presentes, `wlan0` arriba. Quedaba en «Autenticando…» sin pasar: `brcmfmac` se carga ahora con `feature_disable=0x82000` + `roamoff=1` (apaga el supplicant del firmware y el handshake lo hace wpa_supplicant) | `modules/`, `firmware/brcm/` (108 archivos 4364), `hwdetect.sh` |
| Dominio regulatorio | **corregido**: `WIFI_COUNTRY=HN` (era el bloqueo real de 5 GHz en un Mac sin VPD) | `gbos.cfg` línea 135 → `hook.sh` pone `ro.boot.wificountrycode` y `iw reg set` |
| Drivers aplicados al sistema | `.driver-state` = `status=ok` (20261207-152016); backups en `.driver-backup/` | `drivers.sh --status` / `--rollback` |
| AppImages | `Freebuff-0.0.209-linux-x86_64.AppImage` (252 MB, sha256 `63bccb4f…3c9f`) y `claude-desktop-1.24012.11-amd64.AppImage` (133 MB), ambos `chmod +x` | `apps/` |
| Touch Bar | UI Material 3 Expressive, Google Sans Flex embebida (OFL), fondo negro OLED, color solo en botones, 22 perfiles por app (incluye Spotify, YouTube y reproductor de video), widget de medios (onda de sonido adelantable + mini preview de video + 10 s), barra sola a tamaño real (60 px = 2170×60), app y color automáticos, puente `window.gbosTouchBar` al sistema, sliders de brillo y volumen (pista tipo ChromeOS + pulgar redondo), autocorrector por diccionario en la barra, emojis en una sola línea con paginado, movimiento según las reglas de Emil Kowalski (solo transform/opacity, sin border-radius animado, press a 140 ms), detección del color del sistema. **Ya va en el sistema**: `gbos/apps/gbos-touchbar.apk` (host de overlay, `touchbar/host/build.sh`) la pone sola encima de la app y `tb-run.sh` / `tb-exec.sh` mandan perfil y toques | `touchbar/` (102 KB, sin dependencias) + `apps/gbos-touchbar.apk` |

| Equipo objetivo | MacBook Pro 15" 2018 (`MacBookPro15,1`): 34,93 × 24,07 × 1,55 cm,
1,83 kg, Touch Bar de 2170×60 px — por eso la barra mide 60 px de alto y va a
ancho completo | `touchbar/index.html` |
| Arranque / apagado | las animaciones de Google del sistema, **sin
reemplazos** (se quitó el logo propio). `hook.sh` ya no toca los medios: al
empezar el hook borra la consola y la deja callada (`printk` 0, cursor apagado,
fbcon desligado) hasta que Android pinta su animación. Sin recompilar el kernel;
`QUIET_BOOT=0` devuelve el texto de antes | `hook.sh` (`gbos_quiet_boot`) |
| Desbloqueo | **PIN real** de 4–16 dígitos en usuarios 0 y 10 vía
`cmd lock_settings` (`security/pin.sh set|verify|clear|status`). **Huella del
T2**: el SEP está en el bus (`02:00.2 106b:1802`, sin driver), la red del T2
levanta (`cdc_ncm` → `eth0`, `ac:de:48:00:11:22`) y bridgeOS es **23P6068**, el
build con el que se validó el enrolamiento nativo desde Linux; faltan el módulo
`t2_sep_transport` (headers del kernel gbOS) y el HAL de huella de Android —
`security/fingerprint.sh` los comprueba y `security/README.md` documenta las
dos rutas (con y sin macOS) | `security/` |

Lo que **no** se tocó, por pedido: USB (los dos `xhci_hcd` sí están enlazados en
`hw.txt`; solo enumeran teclado interno y el stick), audio, cámara, batería.

## 2. Números del disco (para no romper nada al instalar)

- `disk0s1` EFI 314.6 MB · `disk0s2` APFS macOS 192.4 GB · `disk0s3` **GBOSSYS** 8.6 GB · `disk0s4` **Linux 49.7 GB**.
- macOS solo monta `disk0s3`; `disk0s4` es ext4 de Android y no se ve (normal, no está perdido).
- Libre en `GBOSSYS`: **1.7 GiB** de 8.0 GiB. Los dos AppImages ya gastan 385 MB.

## 3. Requisitos del instalable final (instalación a todo el disco)

1. **Modo instalación completa**: hoy `gbos.cfg` tiene `MODE=boot` y
   `MAC_ALLOW_INSTALL=1`. Para borrar el disco entero hace falta `MODE=install`
   y `GBOS_INSTALL_MODE=clean` (el instalador pide el número de serie igual).
   Con `MAC_ALLOW_INSTALL=0` el SSD interno queda en solo lectura y el modo
   drivers se niega: no cambiar esa línea mientras se pruebe.
2. **Espacio**: un set instalable son `super.img` + `modules/` (≈300 MB) +
   `firmware/` (≈490 MB si va completo) + `linux/debian13-gbos.tar.gz`. Con
   1.7 GiB libres entra justo **si** se usa `DRIVERS_FIRMWARE=mac` (no `full`) y
   se mueven los AppImages fuera de `GBOSSYS` (a `/data` o al stick) — si no,
   `drivers.sh` aborta por espacio (necesita el set + backup + 8 MB).
3. **Orden de armado**: 1) limpiar AppImages de `GBOSSYS`, 2) `drivers.sh --check`
   (no escribe, valida kernel/build id y espacio), 3) `drivers.sh --yes`,
   4) instalar la Touch Bar (`touchbar/`), 5) `doctor.sh snapshot antes`, 6) instalar
   limpio con `MODE=install GBOS_INSTALL_MODE=clean`, 7) `doctor.sh compare`.
4. **Kernel**: los módulos de la USB y los instalados deben ser el mismo release
   **y** build id (`6.18.21-gbos-whl`, `gbos-build-id`); si no coincide, es
   actualización completa, no de drivers.
5. **Touch Bar en el set final**: el host de overlay ya está
   (`gbos/apps/gbos-touchbar.apk`, se compila con `touchbar/host/build.sh`) y el
   `gbos.rc` lo arranca; solo falta el panel físico (sin driver del T2).

## 4. Verificación pendiente (requiere arrancar la Mac)

- Reiniciar sin el stick y mirar `logs/boot-N/kmsg.log`: `brcmfmac` con
  `feature_disable=0x82000`, `iw reg get` en `HN`, y que el Wi-Fi conecte (ya
  no se queda en «Autenticando…»).
- Si el Wi-Fi sigue sin listar: comparar `logs/boot-N/hwdetect.txt` (`== missing firmware`)
  contra `firmware/brcm/`; las líneas `…-X0.bin`/`…-HRPN-m-7.7.bin` con `-2` son
  variantes opcionales de Apple y no son la causa.
- Touch Bar: abrir `touchbar/index.html` en el navegador del contenedor y
  `touchbar.sh --print` para ver el perfil detectado por app.
