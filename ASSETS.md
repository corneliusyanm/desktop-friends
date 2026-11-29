# Assets

Only CC0 or CC BY assets. Every asset in the app is listed here and credited in the About window.

| Asset | Author | License | Source | Used for | Changes |
|---|---|---|---|---|---|
| Shiba Inu, from "Ultimate Animated Animal Pack" (July 2021) | Quaternius | CC0 1.0 | Pack page: https://quaternius.com/packs/ultimateanimatedanimals.html. File: https://poly.pizza/m/y4wdQpg767 | Base model and clips for every dog | Smoothed and subdivided once, converted to the app's model format with all clips on one timeline; recolored per breed at runtime |
| Husky, same pack | Quaternius | CC0 1.0 | https://poly.pizza/m/wcWiuEqwzq | Not used yet (possible base for the golden) | None |
| Tiny Dog Bark | qubodup | CC0 1.0 | https://freesound.org/people/qubodup/sounds/813120/ | Shiba bark (`Resources/Sounds/bark-shiba.wav`) | Freesound HQ preview MP3, trimmed, loudness matched (`tools/normalize_sound.py`, -16 dBFS) |
| WoofSmall.wav | Wdomino | CC0 1.0 | https://freesound.org/people/Wdomino/sounds/517133/ | Golden bark (`bark-golden.wav`) | Same |
| little dog small yip | renprowler | CC0 1.0 | https://freesound.org/people/renprowler/sounds/865966/ | Corgi bark (`bark-corgi.wav`) | Same (turned down 11 dB to match the others) |

## Source files

Kept in `assets-src/quaternius-ultimate-animals/`. Downloaded 2026-11-29 from Poly Pizza,
which hosts Quaternius' own uploads (the pack's Google Drive link was over its download quota).

| File | SHA-256 |
|---|---|
| ShibaInu.glb | 9cbd4f1e12f85024126eab6a2c5706c099196df1a10db74e6c8b67bac3fff54a |
| Husky.glb | a1e107ec4c2c62ce8cad86f750a7f6f9f2065c691dc6f88fce39667d3f4877eb |

Barks are in `assets-src/freesound-barks/`, Freesound's HQ preview MP3s (no account needed),
downloaded 2026-11-29. Each page shows "Creative Commons 0".

| File | SHA-256 |
|---|---|
| shiba-qubodup-813120.mp3 | beca4253a1912ce083d4d59c6e1b6cd59514b0e202f9a6228b39aa54f5d5ca46 |
| golden-wdomino-517133.mp3 | 5032a4039c2430b6b67148fa8fca301b4b256f60dafdbd67cedad2198dc2dc02 |
| corgi-renprowler-865966.mp3 | f5fb8ab0dabdf17c2c441fba09ce7454aa981ff47fd7e5f175f5e35b1c950bff |

## Credits text (About window)

"Dog model and animations by Quaternius (quaternius.com), CC0. Bark sounds by qubodup,
Wdomino and renprowler (freesound.org), CC0."
