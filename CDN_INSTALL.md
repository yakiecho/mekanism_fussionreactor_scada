# CDN installer and updates

The SCADA installer and updater download runtime files through jsDelivr. They do not use the GitHub Contents API.

## Fresh installation

On a ComputerCraft computer, run:

```text
wget https://cdn.jsdelivr.net/gh/yakiecho/mekanism_fussionreactor_scada@main/install.lua install_cdn.lua
install_cdn
```

The installer fetches `manifest.json`, validates the manifest, then downloads every runtime file from the exact commit listed in `sourceRef`.

## Updates

Set `update = true` in `/SCADA/config.lua` to enable update checks at startup. The updater downloads only files whose SHA-256 hash differs from the installed copy. It verifies all downloaded files before replacing the installed files and preserves compatible user settings.

## Manifest publishing

After all Lua checks pass on a push to `main`, GitHub Actions runs `tools/build_manifest.py`. It generates `manifest.json` with SHA-256 hashes and pins its files to the validated source commit. The workflow publishes that manifest as a separate commit.

The manifest URL uses the jsDelivr `main` branch alias. jsDelivr documents branch caching for up to 12 hours. The manifest may therefore take that long to propagate after a release. Every file URL uses a full commit SHA and remains immutable.

The generated manifest contains only runtime files. It excludes tests, workflow definitions, documentation, the installer itself, and the manifest.


## GitHub API fallback

The default installer uses jsDelivr:

```text
install_cdn
```

To use the original recursive GitHub Contents API downloader instead:

```text
install_cdn --github
```

The GitHub mode recursively walks the repository's `contents` endpoint and downloads each file using its GitHub download URL with the file SHA as a cache-busting query. It uses the same staging install, configuration migration, and startup setup as CDN mode. GitHub API rate limits apply in this mode.
