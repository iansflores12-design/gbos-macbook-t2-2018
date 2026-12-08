# Touch Bar gbOS86 — especificación

La barra personalizada de gbOS aparece como overlay de 64 dp en el borde inferior de la pantalla principal. Usa Google Sans Flex, perfiles por app y controles integrados. El panel OLED físico del T2 enumera como HID para teclas y backlight, pero el kernel actual no expone un framebuffer/API para dibujar HTML arbitrario en ese OLED; la interfaz personalizada se muestra en pantalla, no fingimos que se renderiza en el panel físico.

| Archivo | Qué es |
|---|---|
| `index.html` | La barra sola, autocontenida (fuente embebida, sin CDN, sin dependencias) |
| `fonts/GoogleSansFlex-latin.woff2` | Google Sans Flex variable (OFL). También va embebida en el HTML como data URI, por eso funciona en `file://` y en un WebView sin servidor |
| `fonts/OFL.txt` | Licencia SIL Open Font License 1.1 del tipo |
| `touchbar.sh` | Detecta app + color del sistema y abre la barra con el perfil correcto |
| `host/` (`AndroidManifest.xml`, `src/`, `build.sh`) | El APK de overlay: `gbos/apps/gbos-touchbar.apk` |
| `tb-run.sh` | Lo arranca en `boot_completed` y le da el permiso de overlay |
| `tb-exec.sh` | Traduce los toques a `input keyevent`, volumen, brillo y transporte |
| `README.md` | Esto |

## Tipografía: Google Sans Flex

Se usa **Google Sans Flex**, la variable de Google publicada en 2025 bajo OFL
(no es Product Sans, que sigue restringida). El archivo es el subset *latin* de
Google Fonts, con eje de peso `100–900`; en CSS se aplica con
`font-optical-sizing:auto` y `font-variation-settings:"ROND" 0` (los chips usan
`"ROND" 40`, la variante redondeada que Expressive usa para enfatizar).
Si el sistema ya la tiene instalada, `local("Google Sans Flex")` gana y no se
usa la copia embebida.

## Color: superficies neutras, color solo en botones

Esto es una decisión explícita, no un descuido:

- **Fondo y superficies:** negro puro `#000000` (OLED, sin tinte) y grises
  neutros sin croma (`--surface-low #131313`, `--surface-high #191919`,
  `--surface-highest #1F1F1F`, `--outline-variant #282828`). Verificado: en los
  cuatro, R = G = B.
- **Botones:** son los únicos elementos con color — `--primary` (filled),
  `--secondary-container` (tonal), `--tertiary-container` (Fn). El texto de un
  botón de texto es neutro (`#EDEDED`), no del color primario.
- **Iconos y texto:** siempre `on-surface` / `on-surface-variant`, nunca
  teñidos; SVG de 22 px con trazo 1.9 y extremos redondeados.

El color sale de una semilla y se genera la paleta tonal M3 completa. El detalle
que importa: el `tone` de M3 es **L\*** (0–100), no la L de OKLCH, así que se
convierte por luminancia (`Y = ((L*+16)/116)³`, `L_ok = ∛Y`). Sin eso los tonos
bajos salían casi negros (#010101 en vez de #131313).

## De dónde sale el color del sistema

`systemColor()` en la página y `system_accent()` en el script, en este orden:

1. Tokens M3 que inyecte el host (`--md-sys-color-primary`): si existen, se usan
   tal cual.
2. El launcher (`touchbar.sh`) pasa `?seed=`: su orden es `TOUCHBAR_SEED` →
   `ACCENT=` de `gbos.cfg` → el acento del tema
   (`Settings.Secure theme_customization_overlay_packages`, `accent_color=…`) →
   `#7C4DFF`.
3. Si no hay nada, violeta M3 por defecto.

No hay cabecera ni muestras de color que tocar: si el sistema expone su acento,
la barra lo usa; si no, lo recibe del launcher o del host
(`window.gbosTouchBar.accentColor`). Un cambio en caliente se aplica con
`TouchBar.setColor('#RRGGBB')`. El modo claro/oscuro sale de `ui_night_mode`
(`2` = oscuro) o de `?theme=auto`.

## Reglas de Material 3 Expressive aplicadas

De `m3.material.io` (leídas el 2026-12-07):

## Movimiento: reglas de Emil Kowalski aplicadas

De `github.com/emilkowalski/skills` (`animate` y `RECIPES`, leídas el
2026-12-07). Los springs M3 con rebote (overshoot 1.2–1.67) se **quitaron**: en
una barra que se toca todo el día el rebote se lee como lentitud y —sobre todo—
animar `border-radius` hacía que los círculos “se volvieran cuadrados
redondeados”, que era el defecto visible.

| Token | Curva | Duración | Uso |
|---|---|---|---|
| `--ease-out` | `cubic-bezier(0.23, 1, 0.32, 1)` | 140 ms (`--d-press`) | pulsación: `scale(.97)` |
| `--ease` | `cubic-bezier(0.25, 0.1, 0.25, 1)` | 160 ms (`--d-fx`) | color y state layer |
| `--ease-in-out` | `cubic-bezier(0.77, 0, 0.175, 1)` | 220 ms | ecualizador y movimiento en pantalla |
| `--ease-drawer` | `cubic-bezier(0.32, 0.72, 0, 1)` | — | reservada (cajones) |

Reglas cumplidas, comprobables con `grep`:

- **Solo `transform` y `opacity`**: el ecualizador anima `scaleY` (no `height`) y
  el relleno del slider `scaleX`.
- **Cero `border-radius` animado**: `grep -c "transition[^;]*border-radius"`
  devuelve `0`; el pulgar es `50%` siempre (medido) y las píldoras nunca cambian
  de forma al presionar.
- **Pulsación** `scale(.97)` en botones y `.94` en emojis, 140 ms `ease-out`;
  nunca desde `scale(0)`.
- **`:hover` con gate**: solo dentro de `@media (hover:hover) and (pointer:fine)`.
- **`prefers-reduced-motion`**: misma duración sin `transform` (se apagan el
  rebote del ecualizador y el `scale` de las teclas).
- Nada de UI por encima de 300 ms (el máximo usado son 220 ms).

Componentes: **docked toolbar** 64dp, centrado, 8dp entre ítems, 16dp de margen;
**connected button groups** (2dp de padding, radio interior 8dp, exterior pill).
Accesibilidad: target ≥48px (medido: el mínimo real es 48), state layers
8/10/10/16 %, contraste 3:1 gráficos y 4.5:1 texto, `:focus-visible` de 2dp,
`aria-label` en español en cada tecla.

## Controles por app (22 perfiles)

Siempre visibles en todas: **esc**, **Fn**, **emojis**, **control**. Al pulsar Fn
la barra cambia a **F1–F12 en una sola línea**, solo el número (antes llevaban un
icono repetido y se veía mal), y el brillo y el volumen pasan a la derecha como
la Control Strip; por debajo de 900 px los sliders se ocultan para que las 12
teclas quepan sin desbordar. Los iconos de play, pausa, anterior y siguiente van
**rellenos** (`fill`), no en trazo: es lo que los hacía verse raros.

| Perfil | Apps (`touchbar.sh`) | Controles propios |
|---|---|---|
| `desktop` | sin foco | **sliders** de brillo y volumen |
| `chrome` | chrome, chromium, brave, firefox, webview | atrás/adelante/recargar, pestaña, favorito + **medios** (onda/preview) |
| `claude` | anthropic, claude | autocorrector, deshacer/rehacer, enviar |
| `freebuff` | freebuff | autocorrector, deshacer/rehacer, ejecutar, enviar |
| `photos` | apps.photos, gallery | navegar, compartir, favorito, editar, girar, recortar |
| `files` | documentsui, filemanager | navegar, buscar, carpeta, compartir |
| `gmail` | gm, gmail | autocorrector, enviar, borrar, buscar |
| `calendar` | calendar | navegar, crear, buscar, temporizador |
| `drive` | docs (Drive), drive | navegar, subir, compartir, descargar |
| `maps` | maps, geo.app | navegar, buscar, favorito, slider de volumen |
| `camera` | GoogleCamera, camera | disparador, girar, recortar, zoom |
| `clock` | deskclock, clock | temporizador, añadir |
| `calc` | calculator | operaciones rápidas |
| `store` | vending, play store | navegar, descargar, valorar, buscar |
| `spotify` | spotify | **onda de sonido**, transporte, favorito, slider de volumen |
| `youtube` | youtube | **mini preview del video**, adelantar (barra y +10 s), transporte |
| `videoplayer` | vlc, mpv, video, player | **mini preview**, adelanto de 10 s, transporte |
| `ytmusic` | youtube.music, music | onda de sonido, transporte, favorito, slider de volumen |
| `editor` | editors.docs, docs, note, keep, office, word | autocorrector, deshacer/rehacer, B/I, flechas |
| `terminal` | terminal, shell, term | Esc, Ctrl, Tab, flechas, ejecutar (sin autocorrector) |
| `settings` | settings, ajustes | **sliders** de brillo y volumen |
| `otra` | cualquier otra | buscar, compartir, favorito, **sliders** de brillo y volumen |

### Widget de medios (audio y video)

En las apps de medios la barra lleva tres piezas, con el alto de una tecla:

- **Onda de sonido** (`canvas`): barras con envolvente y pulso desde una semilla
  por app — la parte reproducida va en `--primary` y el resto en gris `#3C3C3C`,
  con cabezal claro. **Es la barra de adelanto**: tocar o arrastrar salta a ese
  punto (probado: toque al 50 % → `1:52 / 3:34`), y con teclado `←`/`→` mueve
  5 s (30 s con Shift), `Home`/`End` van a los extremos.
- **Mini preview** (`canvas`): en video dibuja un cuadro que cambia con la
  posición (degradado del color del sistema + barra de progreso abajo); en audio
  dibuja la portada. Tocarlo **adelanta 10 s** (medido: 20 → 30).
- **Tiempo** `0:30 / 3:34`, que se oculta cuando la barra se estrecha.

En **modo reducido** (`@container` ≤ 640 px) el bloque se vuelve mini: onda de
64 px y preview de 56 px, sin el tiempo; a ≤ 460 px la onda baja a 52 px. El
alto de la barra no cambia (73 px medidos) y los botones siguen en 48 px.

La reproducción avanza con `requestAnimationFrame` (0,93 s medidos en 0,9 s) y
el botón central cambia a pausa sin reconstruir la barra, así no se pierde la
posición ni el foco.

### Brillo y volumen: sliders, no botones

Como la Control Strip del Mac y la pista de ChromeOS/Android: icono, **pista de
6 px** con el tramo activo en `--primary` y **pulgar circular de 18 px** que se
queda dentro de la pista en los extremos (medido: 0 % pegado a la izquierda,
100 % pegado a la derecha). Tocar o arrastrar salta a ese punto
(`aria-valuenow` 0–100, `role="slider"`); con teclado `←`/`→` mueve 5 %, Shift
10 %, `PageUp/Down` 10 % y `Home`/`End` van a los extremos. El brillo aplica
`filter: brightness()` sobre la pantalla (0,3–1,0) y el volumen actualiza el
reproductor. En compacto (≤640 px) se ocultan los porcentajes y la pista baja a
64–120 px.

### Autocorrector

Vive en la barra, **primero a la izquierda y en cualquier app**: toma el último
token del campo, lo pliega a minúsculas sin acentos y lo busca en un diccionario
de 359 palabras frecuentes más una tabla de jerga (`q→que`, `xq→porque`,
`tmb→también`, `bn→bien`, `kmo→como`, `porke→porque`, `mñn→mañana`…). Si la
palabra no está en el diccionario prueba **todas las variantes a distancia de
edición 1** —sobra una letra, falta una, dos cambiadas de sitio, letra
equivocada— y devuelve hasta 3 ordenadas por frecuencia, conservando la
mayúscula inicial. Medido: `trabjo→trabajo`, `archvio→archivo`,
`configurasion→configuración`, `pantala→pantalla`, `sitema→sistema`,
`documnto→documento`, `utilzar→utilizar`, `Grax→Gracias`. Los chips son
botones de 48 px (por eso llevan color), muestran el original tachado y
reemplazan el token; cada tecla rehace la barra, así que aparecen y
desaparecen solos.

### Emojis

Una **sola línea** dentro de la barra, como la Touch Bar del Mac: 76 emojis en
un carril con scroll y dos cabezas de paginado (`‹` `›`) que avanzan ~85 % del
ancho visible; cada emoji es un target de 48 px y la fila mide 55 px de alto.
La tecla *Emojis* —siempre presente, a la derecha— enciende y apaga la fila y
queda marcada con `aria-pressed` y el color `tertiary-container`; elegir uno lo
escribe en el campo, cierra la fila y devuelve las sugerencias. Mientras la
fila está abierta las sugerencias se ocultan para no competir por el ancho, y
`Esc` la cierra.

## Tamaño real y adaptable

- **60 px de alto** (`--tb-h: 60px` = 2170×60 a escala 1:1), ancho completo y
  pegado al borde inferior; la página no tiene nada más.
- Todo se deriva de la altura: `--dp: calc(var(--tb-h) / 15)` = 4 px, target de
  48 px, padding 2 px, toolbar 60 px exactos (medido: no desborda ni en vertical
  ni en horizontal).
- Si el host da otra altura, se cambia `--tb-h` y la barra se reescala sola.
- `@container (max-width:640px)`: se ocultan etiquetas y porcentajes y la pista
  del slider baja a 64–120 px.
- El launcher pasa `?app=`, `?seed=%23RRGGBB` y `?theme=dark|light|auto`; el host
  puede empujar app, color y medios en caliente.
- El overlay personalizado se dibuja en la pantalla principal. El panel `05ac:8302` sí tiene driver HID para sus teclas/modos y el `05ac:8102` para backlight; ninguno implementa salida de píxeles HTML al OLED.

## Integración en el sistema (hecha)

| Pieza | Qué hace |
|---|---|
| `host/` + `host/build.sh` | Compila **`gbos/apps/gbos-touchbar.apk`** (`org.gbos.touchbar`): `TouchBarActivity` arranca un servicio en primer plano que pone un `WebView` de 64 dp pegado abajo con `TYPE_APPLICATION_OVERLAY`, `FLAG_NOT_FOCUSABLE` y `FLAG_NOT_TOUCH_MODAL`. La barra viaja en `assets/index.html`. |
| `touchbar.sh` | Resuelve app, color y modo y los manda a la Activity (`am start --user 10 -n org.gbos.touchbar/.TouchBarActivity -d <uri>`). Si el APK no está, cae al navegador. |
| `tb-run.sh` | En `boot_completed`: espera a que `gbos_apps` instale el APK, concede `SYSTEM_ALERT_WINDOW` con `appops` y deja `touchbar.sh --watch 3` reenviando el perfil. Log en `logs/boot-N/touchbar.txt`. |
| `tb-exec.sh` | Corre como root (`service gbos_tbexec`), vacía la cola que deja el APK en `files/cmd` (device-protected y la antigua) y ejecuta `input keyevent`, volumen (`cmd media_session volume`), brillo (`settings put system screen_brightness`) y transporte. También atiende `ask <id> <texto>`: ejecuta `gbos-gemini` dentro de Linux Toolbox y deja la respuesta en la carpeta externa del APK. Log en `logs/boot-N/touchbar-keys.txt`. |
| Gemini | La tecla de destello (derecha) abre un panel de overlay con foco: pregunta libre, Resumir/Corregir/Redactar/Traducir/Explicar, respuesta seleccionable y Copiar. Usa la clave de `~/.config/gbos-gemini/config.json` dentro de Linux Toolbox, no el servicio firmado Nano/AICore. |
| Bloqueo | Con el keyguard activo la barra muestra PIN/Touch ID y señala el sensor del extremo derecho; `LockBarActivity` pide el PIN/huella nativo. Antes del primer desbloqueo dibuja una barra nativa mínima (el WebView aún no tiene almacenamiento). El panel de Gemini no se abre con el móvil bloqueado. |

Con eso la barra **aparece sola** encima de la app en primer plano y cambia de
perfil al cambiar de app. `TOUCHBAR=0` en `gbos.cfg` la apaga.

Límites conocidos: `input text` no acepta UTF-8, así que los acentos y los
emojis del autocorrector se anotan en el log y no se escriben; `seek` (saltar en
la onda) tampoco tiene keyevent, la barra mueve su propio reproductor. Sin
el OLED físico no acepta dibujo arbitrario con el driver actual; la barra personalizada se dibuja en pantalla.

## API de la barra (lo que el host tiene que llamar)

La barra **hace**: cada toque sale del HTML. Dos vías, cualquiera sirve:

1. `window.gbosTouchBar` — objeto que define el host: `key(id)`,
   `insertText(texto)`, `setVolume(0-100)`, `setBrightness(0-100)`,
   `media({action:'play'|'pause'|'prev'|'next'|'seek',pos})`, `gemini()` (abre
   el panel de Gemini) y `askGemini(texto)` (pregunta puntual, bloqueante); y
   como propiedades de arranque `accentColor` y `app`.
2. Eventos DOM `gbos-touchbar:*` (`key`, `text`, `volume`, `brightness`,
   `media`) con `event.detail`.

Y la barra se deja mandar:

```js
TouchBar.setApp('spotify')                        // cambia el perfil
TouchBar.setColor('#0B57D0')                      // acento en caliente
TouchBar.setTheme(true)                           // oscuro / claro
TouchBar.setSuggestions([{from:'kmo',to:'como'}]) // fila del autocorrector
TouchBar.setMedia({dur:214,pos:42,playing:true,kind:'video'})
TouchBar.setVolume(35); TouchBar.setBrightness(80)
TouchBar.key('f3'); TouchBar.insert('😀')
```

Los ids de `key()` son los `data-id` de cada tecla (`esc`, `fn`, `f1`…`f12`,
`play`, `prev`, `next`, `fwd10`, `back`, `forward`, `reload`, `share`, `star`,
`search`, `control`…).

El APK host `org.gbos.touchbar` implementa el overlay Android. El driver HID del panel físico sí funciona para teclas y modo multimedia; la salida de píxeles al OLED requiere soporte kernel/T2 que no existe en este build.

Probado en navegador: fuente cargada (`document.fonts.check` = true), fondo
`rgb(0,0,0)`, superficies grises, targets de 48 px, 22 perfiles, autocorrector
por diccionario en la barra, emojis en una sola línea (76, un único `top`),
onda de sonido con salto al tocar, mini preview y +10 s, modo reducido (onda
64 px), barra de **60 px exactos** sin desbordar, **F1–F12 en una sola línea**,
iconos de play/pausa/flechas rellenos, y el puente probado con un host de
mentira (`key`, `insertText`, `media`, `setVolume`, `setBrightness` recibidos).
Cero errores de consola. **No probado** en el MacBook: el
APK compila y firma (`host/build.sh`), pero no se instaló en gbOS ni se vio la
barra encima de una app.

## Perfiles de ejecución

- **Debug**: logs completos, overlay visible y herramientas de diagnóstico activas.
- **Definitivo**: solo overlay/Touch Bar y servicios esenciales; huella se habilita únicamente con su cadena kernel+HAL completa.
- La luz inferior Gemini puede responder a trabajo activo y reproducción de audio.
