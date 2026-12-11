# MCP during Toolbox design

`toolbox/mcp/server.js` is a Model Context Protocol server (stdio, JSON-RPC 2.0,
no dependencies) that the Toolbox work used to keep the UI honest: it inspects the
app sources, validates the Material 3 token set and exposes live system state
without handing the model a shell.

It is a *design/verification* server, not part of the shipped runtime. The APK
does not include it.

## Capabilities

| Tool | What it answers |
|---|---|
| `toolbox_state` | live `state.json` from `gbos-toolboxd`, or an explicit "not running on gbOS" |
| `toolbox_modules` | each module file, its title and every `TB.cmd(...)` action it can send |
| `validate_tokens` | required M3 tokens present, WCAG contrast for text/outline pairs, elevation ladder monotonic — in light **and** dark |
| `validate_prefs` | coerces a `prefs.json`/settings object: unknown theme, charge mode, GPU or CPU profile are dropped, temperature/max_tokens clamped, bad pill lists reset |
| `touchbar_spec` | geometry (2170×60), input calibration, grab and isolation flags, watchdog timings, from `touchbar/panel.conf` |

Resources: `gbos://toolbox/state`, `gbos://touchbar/spec`,
`gbos://branding/palette`.

## Running it

```sh
node toolbox/mcp/server.js        # then JSON-RPC lines on stdin
```

A client configuration (Claude Desktop / any MCP client):

```json
{
  "mcpServers": {
    "gbos-toolbox": {
      "command": "node",
      "args": ["/postinstall/gbos/toolbox/mcp/server.js"],
      "env": { "GBOS_TOOLBOX_STATE": "/data/local/tmp/gbos-toolbox/state.json" }
    }
  }
}
```

## Session transcript (abridged, real output)

```
→ {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}
← {"result":{"protocolVersion":"2024-11-05","capabilities":{"tools":{},"resources":{}},
             "serverInfo":{"name":"gbos-toolbox","version":"1.0.0"}}}

→ {"jsonrpc":"2.0","id":3,"method":"tools/call",
   "params":{"name":"validate_tokens","arguments":{}}}
← {"ok":true,"issues":[],
   "pairs":{"light":[{"fg":"on-surface","bg":"surface","ratio":16.35,"min":4.5,"ok":true},
                     {"fg":"on-primary","bg":"primary","ratio":5.79,…}],
            "dark":[…]}}

→ {"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"validate_prefs",
   "arguments":{"prefs":{"theme":"neon","power":{"charge_mode":"turbo"}}}}}
← {"ok":false,
   "issues":["theme dropped: \"neon\"","power.charge_mode dropped: \"turbo\""],
   "value":{"theme":"auto","power":{}}}
```

## How it was used

1. **Component inventory** — `toolbox_modules` listed every action per module;
   the daemon was then checked to implement each one (no dead buttons).
2. **Token gate** — `validate_tokens` ran after every palette change. It caught
   a broken elevation ladder in dark mode (a container lighter than the surface
   above it) and confirmed the text pairs stay ≥ 4.5:1 in both themes.
3. **Preferences gate** — `validate_prefs` produced the coercion rules that
   `store.js` now applies on load, so a hand-edited or older `prefs.json` cannot
   put the UI into an unreachable state.
4. **Touch Bar sync** — `touchbar_spec` is the single place that answers
   "2170×60, grabbed, separate card, watchdog 5 s" so the UI copy and
   `panel.conf` cannot drift apart.
5. **System state** — `toolbox_state` gave the schema the modules render, so the
   demo data in the browser and the real fields on the device have the same
   shape.

## Adding a tool

Add an entry to `TOOLS` with its JSON Schema, handle it in `callTool`, and (if it
describes a file) expose it as a resource. Keep it read-only: anything that
changes the system belongs in `gbos-toolboxd`, where it is validated and logged.
