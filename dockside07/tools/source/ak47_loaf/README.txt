"AK" by loafbrr_1 (OpenGameArt.org)
Source: https://opengameart.org/content/ak
License: CC0 1.0 Universal (Public Domain Dedication)
https://creativecommons.org/publicdomain/zero/1.0/

Trimmed for DOCKSIDE 07: only the AK rifle body (with bolt, lock and trigger)
and its separate inserted magazine are kept; geometry was converted from
GLTF/AK.gltf to OBJ (node translations applied) and the six needed PBR
textures (albedo, normal, RMAO) are copied from Textures/.

tools/build_ak47_loaf.gd downsamples the 1024px copies to 512px for the
embedded runtime maps (albedo, normal, RMAO) and saves self-contained .res
meshes, so this source folder is only needed to rebuild the assets.
