# Installation and updates

The installer and updater read the current commit and recursive file tree from the GitHub API. Runtime files are downloaded from the selected transport and pinned to that commit, so one operation cannot mix files from different revisions.

## Fresh installation

Default source: jsDelivr.

```text
wget https://cdn.jsdelivr.net/gh/yakiecho/mekanism_fussionreactor_scada@main/install.lua install_cdn.lua
install_cdn
```

To download runtime files from GitHub instead:

```text
install_cdn --github
```

Both modes discover the complete file list before downloading. The installer displays the total number of files, current file, and progress.

## Automatic updates

Set `update = true` in `/SCADA/config.lua`.

Select the download source with `updateSource`:

```lua
updateSource = "jsdelivr", -- default
-- updateSource = "github",
```

- `jsdelivr`: downloads from jsDelivr.
- `github`: downloads from raw.githubusercontent.com.

The updater uses GitHub's recursive Git Tree API to get the current commit and each file's Git blob SHA. It compares those SHAs with `/SCADA/.update` and downloads only changed or missing files. It does not calculate SHA-256 for installed files, so the pure-Lua hashing timeout is avoided. Download progress shows the changed-file count and current file.

The manifest is no longer used. Runtime file selection is maintained in the installer and updater source lists.
