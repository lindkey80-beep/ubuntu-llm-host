# Data formats

## Base MPK

### `Resources.mpkinfo`
- Header: `<II` version, count.
- Records (20 bytes each): `<IIIII` = `h1` signature, `h2` MurmurHash3-32 of logical path, payload offset, compressed size, flags.
- Pack index: `flags >> 1` (`0` = `Resources.mpk`, `1` = `Resources1.mpk`).
- `h1` bytes: `raw[0] = len(path) & 0xff`, `raw[1:4] = last 3 path bytes`.
- Logical path lookup: MurmurHash3-32(path) matches `h2`, then `h1` validates length/end.

### Payload encodings
- Stored bytes (no recognized magic).
- `ZZZ4`: uint32 LE uncompressed size + LZ4 block.
- `CCCC`: if followed by `ZZZ4`, LZ4 block with 20-byte footer; else stored.
- `\xe2\x06` magic: XOR-masked zlib header/stream.

## `.repository`

Parsed from decompressed `resource.repository`. Contains version, extra u32, semicolon-separated
type and folder lists (wide folder list when sentinel `0xFFFF` present), then entries:
`<HHB>` type/unk/flag, 16-byte hash, `<H>` name length + name bytes, `<HHH>` folder/type/related
indices and count, then `count * 16` related hashes. Hash-to-path format:
`ab/abcdef12-3456-7890-abcd-ef1234567890`.

## `.skeleton`, `.anim`, ACL clips, SkinSkeleton

- `.skeleton`: magic + string table (u8 count, NUL keys), then u32 `data_start-12`, varint
  node count, BFS schema of `(key_index, child_count)` varint pairs, then tokens
  `[0][type]`: 1=NUL string, 2=u32, 3=u8, 5=f32, 6=f64. Nodes/sockets expose
  `identifier` and `transform` (`row0..row3`, row-vector 3x4 matrices).
- `.anim`: u32 duration ms at offset 32; u16 track count at 48; tracks
  `[u8 len][name][u16 id]`; embedded ACL `CompressedClip` tag `0xac10ac10` (clip starts
  8 bytes before tag).
- ACL clip: 16-byte `CompressedClip`, 32-byte header (bone/segment counts, variable
  formats `4/3/3`, range reduction flags, sample count/rate, relative offsets), 20-byte
  segment headers, bitsets, clip/segment ranges, variable bit-rate tracks. Rotations are
  positive-W quaternions; translation `.w` is ignored (SSE read-ahead garbage in the
  reference decoder). Viewer keyframes are exported at native 60/120 Hz.
- `.MESSIAH` SkinSkeleton: `.MESSIAH` header, u16 bone count at offset 18, records
  `[u8 name_len][12f inverse-bind row-vector matrix][name]`.
- Skinned mesh stream 2 `W4B_I4B`: per vertex 4 byte weights (sum 255) and 4 byte bone
  indices into the SkinSkeleton bone list.

## `.MESSIAH` v8 mesh

Offset 0x10: marker/submesh packed value (`b[0x10:0x14] == 00 00 01 00`, upper 16 bits = submesh count).
Offset 0x14: `<II>` vertex count, index count. Then four length-prefixed format strings
(e.g. `P3F_N4B_T2F_T4F`), 10-float bbox, submesh table (`istart, icount, vstart, vcount`),
uint16 index buffer, interleaved vertex streams (stride from `fmts[0]`).
Normals are accumulated from triangle winding (negated for outward normals) and normalized.

## Materials and textures

- Base material: text/binary material payload scanned for `tBaseMap`, `tNormalMap`, `tMixMap` UUIDs; related `Texture2D` naming fallback (`_d`, `_n`/`_nor`, `_m`/`mix`).
- Optic material binary: header + name + submesh count; each submesh has UUID-prefixed shader/name string, pipeline string, u32, newline-separated `key=value` properties.
- `Texture2D` payload starts `02 02 02 01`; byte 5 is ASTC format (`0x2b` = 8x8, `0x26` = 4x4); from 0x28: mip records `<IHHHHI>` + 4-byte tag (`NNNN` or `ZZZ4`) + data.

## Generated viewer data

- `data/textures.js`: `window.AK_TEXTURES = { "<name>": "data:image/jpeg;base64,..." }`
- `data/parts.js`: `window.AK_CONFIG = {"slots":[...]};` and `window.AK_PARTS = { "<key>": {...} }`
  - Base part: interleaved rounded `vbo` (x,y,z,nx,ny,nz,u,v) + `idx`.
  - Optic part: `vbo` + `groups[]` with `idx`, per-group `textures`, `label`.
- `manifest.json`: `gun_id`, `weapon`, `source`, `slots[]`, `sockets[]`, `skeleton`, `textures[]`,
  `note`, `patch_version`, `patch_sections`, `texture_count`, `optics[]`, `notes[]`.
- Assets: `assets/textures/<name>.png`, `assets/meshes/<mesh>.obj` + `.mtl`.
