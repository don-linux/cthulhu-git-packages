# Cthulhu Git packages

Signed APT and RPM indexes for [Cthulhu Git](https://github.com/don-linux/Cthulhu-Git), plus `install.sh`.

GitHub Pages for this repository should publish the default branch from `/` (root). After Pages is on, the site is:

`https://don-linux.github.io/cthulhu-git-packages/`

## What Fernando uploads once

1. Copy this folder to `don-linux/cthulhu-git-packages`.
2. Put the **public** key at the repository root as `gpg.key` (ASCII-armored). That is the file `install.sh` downloads. Do not commit the private key.
3. Enable GitHub Pages from the default branch, folder `/`.

`install.sh` is POSIX `sh`. Run it with `sh install.sh` (or `chmod +x install.sh` first). On Debian/Ubuntu with `sudo` it installs the `cthulhu-git` package from this repository. On Fedora with `sudo` it uses DNF. Otherwise, or with `--portable`, it installs the `.tar.gz` under `~/.local`.

Until the first `v*` tag, the pool and the RPM metadata are empty: the `channels` job in `Cthulhu-Git`'s `release.yml` writes them.

## Test overrides

- `CTHULHU_GIT_BASE_URL` — directory that holds the GitHub Release files (`checksums.txt`, `.tar.gz`, `.dmg`, …). Default: `https://github.com/don-linux/Cthulhu-Git/releases/latest/download`.
- `CTHULHU_GIT_PACKAGES_URL` — this repository's Pages (or a local HTTP root). Default: `https://don-linux.github.io/cthulhu-git-packages`.
