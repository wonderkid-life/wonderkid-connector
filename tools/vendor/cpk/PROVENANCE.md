# Football Life CPK reader

`cpkread.py` is copied unchanged from Matozanato/FootballLife-new-leagues at tag `modstudio-0.2.5.1`, under the accompanying MIT license (copyright 2026 Matozanato).

Source: https://github.com/Matozanato/FootballLife-new-leagues/blob/modstudio-0.2.5.1/tools/cpkread.py

License: https://github.com/Matozanato/FootballLife-new-leagues/blob/modstudio-0.2.5.1/LICENSE

Retrieved: 5 November 2026. The reader uses the Python standard library and supports CRILAYLA compression. It extracts user-provided local game archives; no game data is distributed here.

The Node adapter `src/bridge/football-life-database.mjs` implements table formats verified against the same tag's `tools/playeredit.py`, `tools/rename.py`, `tools/pesdb.py` and `tools/mkkits.py`. Its game-font normalization is adapted from `pesdb.py` under the same license. Its seven-skill attribute translation and synthetic test fixtures are original prototype rules. No game execution has verified this adapter yet.
