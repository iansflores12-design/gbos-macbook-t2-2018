# Toolbox

The Toolbox is the control surface for the Linux subsystem, power/GPU, the Touch
Bar and Gemini. It is two pieces:

| Piece | Runs as | Path |
|---|---|---|
| UI + Android host (`org.gbos.toolbox`) | user 10 | `toolbox/app/`, APK `apps/gbos-toolbox.apk` |
| Daemon `gbos-toolboxd` | root | `toolbox/bin/gbos-toolboxd` |

The UI never touches hardware. It reads one JSON document and appends one line
per action:

```
app  --read-->  /data/local/tmp/gbos-toolbox/state.json   (0644, written by the daemon)
app  --write--> /data/user_de/10/org.gbos.toolbox/files/cmd
daemon --drain--> executes, writes state.json + toolboxd.log
```

That is the same contract as the Touch Bar (`touchbar/tb-exec.sh`): an app
with no permissions and a root worker that validates commands.

Since 2.0 the app is **native Android views** (`toolbox/host/src/org/gbos/toolbox`),
not a WebView: `Store` does the two file operations above, `Ui` builds Material 3
pieces from platform widgets and the system's dynamic colours (light/dark and the
wallpaper accent follow Settings), and one `*Page` class per module. Motion is
transform/opacity only and is skipped when the system disables animations. The
old HTML app in `toolbox/app` stays as a browser demo and as the design
reference; it is not packaged. Differences: the app has no `prefs.json` any more
(the daemon's state is the only source), and SVG icons from the vault are not drawn.
Rollback: the previous APK is in `.repair-backup-20261211/gbos-toolbox-webview-v1.apk`.

## Building and installing

```sh
cd toolbox/host && ./build.sh          # -> ../../apps/gbos-toolbox.apk
adb install -r ../apps/gbos-toolbox.apk   # or: pm install -r …
```

`build.sh` uses `ANDROID_SDK` or `~/Library/Android/sdk`, picks the newest
build-tools/platform, compiles `toolbox/host/src` and `res/` and signs with a local
debug key (never committed). The daemon ships with the payload
(`toolbox/` is in `install.sh`'s `DIRS`) and is started by `hook.sh` when
`TOOLBOX=1` (default).

Browser preview (demo bridge, no root):

```sh
cd toolbox/app && python3 -m http.server 8765 --bind 127.0.0.1
# http://127.0.0.1:8765/index.html
```

The banner says **Demo** whenever `gbosToolbox` is absent; in that mode actions
render locally and nothing is executed.

## Design system

Material 3 Expressive tonal surfaces and shapes, spring motion through
`--spring-*` tokens, transitions restricted to `transform`/`opacity`, and
`@media (prefers-reduced-motion: reduce)` collapsing every duration to 1 ms
without removing state changes. `juice.css` holds the expressive layer
(elevation, glow, ripple, press physics) and is imported before `styles.css`
overrides.

`toolbox/mcp/server.js` validates the tokens (presence, WCAG contrast,
elevation ladder) in light and dark; see `docs/MCP.md`.

## Modules and their commands

| Module | File | Commands sent to the daemon |
|---|---|---|
| 1. Linux & Storage | `js/modules/linux.js` | `linux.start`, `linux.stop`, `linux.restart`, `linux.check`, `linux.pkg`, `linux.apps`, `icon.import`, `icon.remove`, `pin.add`, `pin.remove` |
| 2. Energía y GPU | `js/modules/power.js` | `cpu.profile`, `cpu.mode`, `gpu.set`, `charge.set`, `charge.limit`, `charge.full`, `charge.off` |
| 3. Touch Bar | `js/modules/touchbar.js` | `touchbar.layout`, `touchbar.applayout`, `touchbar.pill`, `touchbar.pills.set`, `touchbar.shortcut.add`, `touchbar.shortcut.remove`, `touchbar.touchonly`, `touchbar.check` |
| 4. Gemini | `js/modules/gemini.js` | `gemini.engine`, `gemini.key.add`, `gemini.key.del`, `gemini.key.enable`, `gemini.key.move`, `gemini.test`, `gemini.model`, `gemini.params`, `face.enroll`, `face.clear` |
| 5. Apps | `js/modules/apps.js` | `apps.install`, `apps.uninstall`, `apps.icon.grab`, `apps.icon.theme`, `apps.icon.pin`, `apps.themed`, `apps.refresh` |

All of them are implemented in `toolbox/bin/gbos-toolboxd`; an unknown operation
is logged and ignored, never fatal.

## Persistence and validation

| What | Where | Validated at start by |
|---|---|---|
| UI preferences (theme, active module, last form values) | app `prefs.json` (device-protected) | `store.js` on load; unknown theme falls back to `auto` |
| Settings mirrored for the daemon | `state.json` → `prefs` | daemon merges defaults on every build |
| Energy profile, GPU preference | `gbos-power-pref.json` via `power/gpu-select.sh`, `powerctl.sh` | `power_json` reads them, never invents values |
| Adaptive charging | `gbos-charge.json` (0600) | `power/charge.sh` clamps the limit to 50–100 |
| API keys | `~/.config/gbos-gemini/config.json` (0600, in the Linux rootfs) | `tools/gemini/gemini.py` refuses malformed entries; UI only ever sees `sk-…abcd` masks |
| Icons | `/postinstall/gbos-icons/` + rootfs `~/.local/share/icons/gbos` | `tools/linux/gbos-icon` re-renders missing sizes |
| Touch Bar shortcuts | `gbos-toolbox/shortcuts.tsv` (0600) | daemon trims to 6 and re-derives ids |
| Touch Bar app layouts | `gbos-toolbox/app-layouts.kv` | last-writer wins; unknown app → default layout |
| Iconos de apps (bóveda) | `/data/gbos-icons/` (PNG/WebP/SVG + `<clave>-themed.svg`), preferencias en `gbos-toolbox/apps.kv` | el daemon sólo sirve claves saneadas; el bridge no puede leer otra ruta |
| Color del tema | **lo lee del sistema** en cada refresco (caché 90 s); `apps.kv` sólo guarda si hay anulación manual | `normalize_hex` rechaza cualquier cosa que no sea RGB(A) hex |

Nothing from `state.json` is written back blindly: the daemon rebuilds the
document from the system on every refresh, so a corrupted or stale file cannot
pin the UI to a wrong state.

## Touch Bar preferences (Módulo 3)

The UI persists: visible pills (`TOUCHBAR_PILLS`), the Desktop shortcuts
(`shortcuts.tsv`) and Touch-Only (`TOUCHBAR_TOUCH_ONLY`) in
`/data/local/tmp/gbos-toolbox/touchbar.kv`.

`touchbar.sh` reads that file and passes `pills=`/`touchonly=` to the renderer,
which also accepts live updates:

```js
TouchBar.setPrefs({ pills: ['bright','vol','kbd'],
                    shortcuts: [{label:'Files', icon:'▤', exec:'com.android.documentsui'}],
                    touchOnly: false })
TouchBar.setGeminiState('thinking')   // idle|ready|thinking|talking|error
```

Shortcuts call `TouchBarBridge.launch(target)`: a package name opens the app
(`monkey -p`), a path or a line with a space runs it through `linuxd` inside the
rootfs. Per-app layouts keep their own group set; an app with no layout gets the
default one, and Touch-Only hides the shortcuts group without touching the saved
preferences, so leaving the mode restores the previous bar exactly.

Gemini on the bar: the glowing button calls `gemini()`, the bar switches to
input/dictation, and `askGemini(prompt)` returns JSON. Leaving input mode
restores the previous app layout — the renderer keeps it in `state.app` and the
daemon in `TOUCHBAR_LAST_LAYOUT`; the panel's glow goes back to `idle` on the
`error`/`talking` timers rather than being left lit.

## Módulo 5 — Apps

Instala APK (`pm install -r -g`), roba el icono de cualquier app instalada y
guarda una copia en la bóveda antes de desinstalar. La desinstalación **no toca
el entorno Linux**: son sistemas separados, y el icono copiado sigue disponible
aunque el APK de origen ya no exista.

* **Robar icono** (`apps.icon.grab`): `tools/apps/gbos-apk-icon` localiza el APK
  con `pm path`, elige el PNG/WebP de mayor densidad (prefiere `ic_launcher`,
  luego `ic_launcher_foreground`, luego cualquier `*icon*`) y lo deja en la
  bóveda con 0644. Si la app sólo tiene un icono adaptativo en XML, lo dice en
  lugar de inventar uno.
* **Iconos temáticos** (`apps.themed`, `apps.icon.theme`): genera
  `<clave>-themed.svg`, un SVG autocontenido que pasa el icono a monocromo con
  el **color de acento del sistema** (`feColorMatrix` sobre la luminancia, alfa
  original intacto). El color no lo elige la Toolbox: se lee de Android, en este
  orden — `settings secure theme_customization_overlay_packages`
  (`accent_color`), `settings secure accent_color`, overlay de color habilitado
  (`cmd overlay list`), `persist.sys.theme.accent`. Si el sistema no expone
  ninguno, se usa un gris neutro y `tint_source` queda en `fallback` (la UI lo
  dice); nunca se inventa un color de marca. El modo manual existe sólo como
  anulación explícita (`apps.tint mode=manual`). No requiere ImageMagick ni
  ffmpeg en el dispositivo.
* **Aplicar a Linux** (`apps.icon.pin`): copia el icono al espacio compartido,
  lo importa con `gbos-icon` dentro del rootfs y queda en
  `~/.local/share/gbos/icons` + hicolor (dock, escritorio, Launchpad, Touch Bar).
* **Desinstalar** (`apps.uninstall`): conserva el icono por defecto; rechaza
  paquetes del sistema (`org.gbos.toolbox`, `org.gbos.touchbar`,
  `os.gbos.linuxhost`). El resultado legible de cada operación viaja en
  `state.apps.result` y se muestra como aviso en el módulo.

Límites honestos: etiquetas e iconos se obtienen del APK, no de los recursos
del lanzador; apps con icono sólo adaptativo necesitan importar un PNG; y el
tema se aplica a lo que muestra la Toolbox y a los accesos Linux, no a la
caché del launcher de Android.

## Demo data

In browser demo mode the modules show synthetic numbers (battery 84 %, 41 GB
free) so the layout can be reviewed. The banner and every metric are labelled;
nothing is written. On the device the same fields come from `state.json`, and a
missing value renders as `—`, never as a plausible fake.

## Verification

```sh
sh -n toolbox/bin/gbos-toolboxd
GBOS_STATE=/tmp/tbtest sh toolbox/bin/gbos-toolboxd --once   # writes state.json
jq -e . /tmp/tbtest/gbos-toolbox/state.json
node toolbox/mcp/server.js < /dev/null                       # starts, exits on EOF
cd toolbox/host && ./build.sh                                # APK builds and verifies
```
