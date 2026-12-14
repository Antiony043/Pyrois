# Pinned Zift Source

- Upstream: [DynamiByte/Zift](https://github.com/DynamiByte/Zift) `1.0.0-dev.2` (commit `5e5728485c13019e1ac2f00f3c3a7f45fa0b7d30`)
- Compression: [Zstandard](https://github.com/facebook/zstd) (bundled C sources)
- Licenses: AGPL-3.0 (`LICENSE.txt`) and Zstandard BSD (`zstd-LICENSE.txt`)
- Embedded algorithms: xxHash mixing/finalization in `source/src/core/xxh128.zig` (Copyright (c) Yann Collet, BSD-2-Clause); HDiffPatch matcher and rolling-hash table in `source/src/match/index.zig` and `source/src/match/rolling.zig` (Copyright (c) 2012-2017 HouSisong, MIT)
- Integration: Compiled from `vendor/zift/source/` directly into `Pyrois.exe` for `.ziff` client delta updates.
