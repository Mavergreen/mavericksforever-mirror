# mavericksforever-mirror

A byte-exact copy of every download seen of two installers that
[Mavericks Forever](https://mavericksforever.com) serves at one URL each and overwrites with each
release:

| Short name | Download | Upstream |
| --- | --- | --- |
| `aquatransport` | <https://mavericksforever.com/downloads/AquaTransport.dmg> | [Wowfunhappy/AquaTransport](https://github.com/Wowfunhappy/AquaTransport) |
| `mip` | <https://mavericksforever.com/downloads/MIP.dmg> | [Wowfunhappy/MIP](https://github.com/Wowfunhappy/MIP) |

A build pinned to an older version can't fetch it from upstream any more. `observer.yml` looks
at each URL every day and files each new download here before anything pins it
(`bin/observe.sh`, `bin/mirror.sh`; the list is `bin/products.sh`). It also records each
version seen and its SHA-256 in `<short name>.json` on the `observed` branch, which Renovate
reads to propose bumps.

## Releases

- One release per download, tagged `<short name>-<version>-<first 12 hex digits of its SHA-256>`,
  such as `aquatransport-2026.12.08-57c08b150508` or `mip-2026.11.25-7c5fc4cfb073`. The version is
  the installer package's own (`Wowfunhappy.AquaTransport`, `com.Wowfunhappy.MavMIP`), read from
  its Distribution file. If upstream replaces a version's bytes without changing the version, the
  new bytes get their own release beside the old.
- Releases filed before 2026-12-13, when this repo was `aquatransport-mirror`, are Aqua Transport's
  alone and tagged `<version>-<first 12 hex digits>`, such as `2026.11.17-933d5d34d302`. They stay
  as they are.
- The DMG (`AquaTransport.dmg`, `MIP.dmg`), unchanged.
- `<name>-source-<commit>.tar.gz`: GitHub's tarball of the upstream repo at that commit.
- The notes give the full SHA-256, the date first seen, and the source commit.

Nothing here is ever deleted or replaced. Check what you fetch against the SHA-256 you pinned.

## Licenses

Aqua Transport is under the MIT license in [LICENSE](LICENSE). Its DMG also bundles OWL
([Open Wireless Link](https://github.com/seemoo-lab/owl)), which is under the GNU GPL, version 3.
Its source, with its license text, is in each Aqua Transport release's source tarball under
`deps/owl/`, alongside the build scripts and the libev and OpenSSL sources the build uses.

MIP is under the X11 license in [LICENSE.MIP](LICENSE.MIP), verbatim from upstream; it is also in
each MIP release's source tarball.

Upstream tags no builds, and the binaries say nothing of the commit they came from. So each
source tarball is upstream's default branch at the moment the download was first seen: the best
match available, not a proven build commit. If you need the exact source of a binary here, ask
the author in the upstream repo's issues.
