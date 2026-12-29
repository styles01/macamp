# MacAMP plugin registry (Phase 4 offline scaffold)

This directory is a Blood 0.0.25 package and a member of the root `workspace.blood`.
It does not modify the application, sound, packaging, or GitHub files.

## Manifest and registry

- `plugin.blood` is the Spotify plugin's JSON manifest. Despite the filename,
  it is data rather than a Blood declaration; `package.blood` excludes it from
  compilation with a `Batch` rule. Its fields are `name`, `version`, `entry`,
  and `permissions`.
- `registry.blood` defines `Manifest`, JSON parsing/validation, a named
  `Registry`, and the explicit lifecycle contract
  `Unloaded -> Loading -> Loaded -> Unloading -> Unloaded`. `load` and
  `unload` begin a phase; the host invokes the entry/adapter and then calls
  `finish_load`, or closes resources and calls `finish_unload`. `mark_failed`
  records adapter failure; `Failed` may be loaded again or discarded through
  `unload`/`finish_unload`. The registry owns metadata and lifecycle state; it
  does not execute arbitrary plugin code.
- `USER_REGISTRY_PATH` reserves `~/Library/Application Support/MacAMP/plugins/`
  for future external plugin discovery. This pass only registers the built-in
  manifest; it does not perform filesystem discovery.
- `protocol.blood` defines the plugin `Order`/`Told` extension contract. The
  first variants mirror `macamp.Order`/`macamp.Told`; `Track` and `Volume` are
  plugin extensions. The host maps between these types and the app types.

## Spotify scaffold

`spotify.blood` accepts canonical `spotify:track:<22-character-base62-id>` URIs
and `https://open.spotify.com/track/<id>` URLs (including query strings). It
can retain the canonical track URI, clamp volume, handle pause/stop, and unload
cleanly. Play and seek explicitly return a credential-required error. The
manifest entry `macamp.plugins.spotify.plugin_main` returns `1` until a host
wires a librespot adapter. The intended adapter boundary is Bloodify's
`librespot.Session.open`/`Session.close` and `Song.read`/`Song.seek`, with the
session kept on its own task and closed during unload. That adapter and its
package dependency are not wired in this offline pass.

**Remaining blocker:** no Spotify Premium/Developer credentials or librespot
adapter have been supplied. No network connection, sign-in, or working Spotify
playback is claimed. The manifest's `network`, `keychain`, and `audio` permissions
are declarations for the future adapter, not grants or credential handling.

## Offline checks

From the repository root, with `source env.sh`:

```sh
blood check plugins
blood test plugins
blood lint plugins
```

The package batches use workspace-root-relative paths (`plugins/*.blood`) and
separate source/test batches. The tests cover manifest parsing, registry
transitions, URI forms, and the credential-gated scaffold.
