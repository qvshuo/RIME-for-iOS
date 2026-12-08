# Third-Party Notices

This project bundles prebuilt binaries and RIME data under their own licenses.
The app source code itself is MIT licensed (see `LICENSE`). Unless noted
otherwise, each entry's full license text is available at the linked upstream
source and at the canonical SPDX link listed in
[License references](#license-references).

## Compiled into `Frameworks/*.xcframework`

Static libraries cross-compiled for iOS by `scripts/build-librime.sh` from the
[RIME project](https://github.com/rime) toolchain and vendored as xcframeworks.

| Component | Version | License | Copyright |
|---|---|---|---|
| [librime](https://github.com/rime/librime) | 1.18.0 | BSD-3-Clause | RIME Developers |
| [boost](https://www.boost.org/) (filesystem, regex, atomic) | 1.92.0 | Boost Software License 1.0 | Boost Authors |
| [spdlog](https://github.com/gabime/spdlog) | 1.17.0 | MIT | Gabi Melman and contributors |
| [fmt](https://github.com/fmtlib/fmt) | 12.2.1 | MIT | Victor Zverovich and contributors |
| [leveldb](https://github.com/google/leveldb) | 1.23 | BSD-3-Clause | Google |
| [marisa-trie](https://github.com/s-yata/marisa-trie) | v0.3.1 | BSD-2-Clause OR LGPL-2.1-or-later | Susumu Yata |
| [OpenCC](https://github.com/BYVoid/OpenCC) | ver.1.4.2 | Apache-2.0 | OpenCC Contributors |
| [yaml-cpp](https://github.com/jbeder/yaml-cpp) | 0.9.0 | MIT | Jesse Beder |

The main app uses [ZIPFoundation 0.9.21](https://github.com/weichsel/ZIPFoundation/tree/0.9.21) under the MIT license to unpack matching OpenCC resources.

The librime build merges these plugins (`BUILD_MERGED_PLUGINS=ON`):

| Plugin | Version | License | Copyright |
|---|---|---|---|
| [librime-lua](https://github.com/hchunhui/librime-lua) | `68f9c36` | BSD-3-Clause | librime-lua Developers |
| Lua | 5.5.1 | MIT | PUC-Rio |
| [librime-octagram](https://github.com/lotem/librime-octagram) | `dfcc151` | BSD-3-Clause | RIME Developers |

## Downloaded RIME data

RIME for iOS downloads pinned source files and deploys them on first use. Sources and their licenses are listed below.

| Content | Source | License |
|---|---|---|
| `default.yaml`, `symbols.yaml`, `essay.txt` | [librime](https://github.com/rime/librime) `data/minimal` (as shipped by squirrel 1.1.2; `default.yaml` carries two RIME for iOS edits: `schema_list` and `menu.page_size`) | BSD-3-Clause |
| `luna_pinyin.schema.yaml`, `luna_pinyin.dict.yaml`, `luna_pinyin_simp.schema.yaml`, `pinyin.yaml` | [rime-luna-pinyin](https://github.com/rime/rime-luna-pinyin) | LGPL-3.0 |
| `opencc/` (conversion data) | [OpenCC](https://github.com/BYVoid/OpenCC) ver.1.4.2 | Apache-2.0 |
| `cn_dicts/`, `en_dicts/`, `lua/`, `enhanced.gram`, `melt_eng.*`, `luna_pinyin_extended.dict.yaml`, `default.custom.yaml`, `luna_pinyin.custom.yaml` | [qvshuo/luna-pinyin-enhanced](https://github.com/qvshuo/luna-pinyin-enhanced) (formerly qvshuo/squirrel) | GPL-3.0 |

Notes on the aggregated qvshuo data (per its README):

- `cn_dicts/` is curated from the core dictionaries of
  [Blossom Rime](https://github.com/gaboolic/rime-frost) (白霜拼音),
  fcitx5-pinyin-zhwiki, and [rime-luna-pinyin-custom-dict](https://github.com/qvshuo/rime-luna-pinyin-custom-dict).
- `en_dicts/`, `melt_eng.*`, and `lua/reduce_english_filter.lua` come from
  [rime-ice](https://github.com/iDvel/rime-ice) (雾凇拼音), GPL-3.0;
  `lua/date_translator.lua` and `lua/convert_ar_num_to_zh.lua` provide date and time candidates.
- `enhanced.gram` is the grammar model committed by
  [qvshuo/luna-pinyin-enhanced](https://github.com/qvshuo/luna-pinyin-enhanced).
- `default.custom.yaml` follows upstream with the Japanese schema entry removed;
  `luna_pinyin.custom.yaml` is copied verbatim.

## License references

| License | Canonical text |
|---|---|
| BSD-2-Clause | <https://opensource.org/license/bsd-2-clause> |
| BSD-3-Clause | <https://opensource.org/license/bsd-3-clause> |
| MIT | <https://opensource.org/license/mit> |
| Apache-2.0 | <https://www.apache.org/licenses/LICENSE-2.0> |
| Boost Software License 1.0 | <https://www.boost.org/LICENSE_1_0.txt> |
| LGPL-2.1-or-later | <https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html> |
| LGPL-3.0 | <https://www.gnu.org/licenses/lgpl-3.0.html> |
| GPL-3.0 | <https://www.gnu.org/licenses/gpl-3.0.html> |