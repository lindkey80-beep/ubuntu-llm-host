"""Embedded viewer frontend sources and README generator.

The viewer frontend is kept inside this Python module on purpose: the tracked
``bsdata/`` folder only contains Python files and Markdown documentation. The
build writes these strings out as ``index.html``, ``style.css``, and
``viewer.js`` in the output bundle.
"""

from __future__ import annotations

from pathlib import Path

VIEWER_HTML = r"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Blood Strike — AK-47 (gun_id 40) Asset Viewer</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<canvas id="gl"></canvas>
<div id="vignette"></div>
<div id="loading"><div class="spinner"></div><span id="loadingText">Decoding textures…</span></div>

<aside id="panel">
  <div class="brand">
    <div class="badge">BLOOD STRIKE · GUN_ID 40</div>
    <h1>AK-47 <span>// Base &amp; Attachments</span></h1>
    <p class="sub">Extracted mesh parts, materials &amp; ASTC textures<br>AR01v13 · Effect_com/ytwf · Char/Weapon/AK47</p>
  </div>

  <div class="stats" id="stats">
    <div><b id="statParts">0</b><span>parts</span></div>
    <div><b id="statTris">0</b><span>triangles</span></div>
    <div><b id="statTex">0</b><span>textures</span></div>
  </div>

  <div class="controls">
    <div class="toggles">
      <label class="switch"><input type="checkbox" id="autoRotate"><span class="track"></span>Auto-rotate</label>
      <label class="switch"><input type="checkbox" id="normalToggle" checked><span class="track"></span>Normal map</label>
      <label class="switch"><input type="checkbox" id="wireToggle"><span class="track"></span>Wireframe</label>
    </div>
    <div class="slider">
      <div class="slider-label"><span>Exploded view</span><output id="explodeOut">0%</output></div>
      <input type="range" id="explode" min="0" max="100" value="0">
    </div>
  </div>

  <div class="slot-head">
    <span>Attachments &amp; Parts</span>
    <button id="resetView" title="Reset camera">Reset view</button>
  </div>
  <div id="slots"></div>

  <footer>
    <span>Drag to orbit · Scroll to zoom</span>
    <span id="activeInfo"></span>
  </footer>
</aside>

<script src="data/parts.js"></script>
<script src="data/textures.js"></script>
<script src="viewer.js"></script>
</body>
</html>
"""


VIEWER_CSS = r""":root {
  --bg: #0b0d11;
  --panel: rgba(15, 18, 24, 0.86);
  --line: rgba(255, 255, 255, 0.08);
  --text: #e9edf3;
  --muted: #8d98a8;
  --accent: #ffb454;
  --accent2: #ff7a3c;
  --green: #5fe0a0;
}
* { box-sizing: border-box; }
html, body {
  margin: 0; height: 100%; overflow: hidden;
  background: var(--bg); color: var(--text);
  font-family: "Segoe UI", Inter, system-ui, -apple-system, sans-serif;
  -webkit-font-smoothing: antialiased;
}
body {
  background:
    radial-gradient(1100px 700px at 38% 42%, #2a313d 0%, #171b23 42%, #0b0d11 78%);
}
#gl {
  position: fixed; inset: 0; width: 100%; height: 100%;
  display: block; touch-action: none; cursor: grab;
}
#gl:active { cursor: grabbing; }
#vignette {
  position: fixed; inset: 0; pointer-events: none;
  background:
    radial-gradient(ellipse at 40% 45%, transparent 45%, rgba(0,0,0,0.42) 100%),
    linear-gradient(180deg, rgba(0,0,0,0.25), transparent 22%, transparent 75%, rgba(0,0,0,0.35));
}

#panel {
  position: fixed; top: 16px; right: 16px; bottom: 16px; width: 348px;
  display: flex; flex-direction: column;
  background: var(--panel);
  border: 1px solid var(--line);
  border-radius: 16px;
  backdrop-filter: blur(18px) saturate(1.25);
  -webkit-backdrop-filter: blur(18px) saturate(1.25);
  box-shadow: 0 24px 70px rgba(0,0,0,0.55), inset 0 1px 0 rgba(255,255,255,0.06);
  overflow: hidden; z-index: 10;
}
.brand { padding: 20px 20px 14px; border-bottom: 1px solid var(--line); }
.badge {
  display: inline-block; font-size: 10px; letter-spacing: 0.14em; font-weight: 700;
  color: var(--accent); background: rgba(255, 180, 84, 0.1);
  border: 1px solid rgba(255, 180, 84, 0.28);
  padding: 4px 8px; border-radius: 999px; margin-bottom: 10px;
}
.brand h1 { margin: 0; font-size: 26px; letter-spacing: -0.02em; font-weight: 800; }
.brand h1 span { font-size: 13px; font-weight: 600; color: var(--muted); letter-spacing: 0.01em; margin-left: 4px; }
.brand .sub { margin: 8px 0 0; font-size: 11.5px; line-height: 1.55; color: var(--muted); }

.stats {
  display: grid; grid-template-columns: repeat(3, 1fr);
  border-bottom: 1px solid var(--line);
}
.stats > div { padding: 11px 8px; text-align: center; border-right: 1px solid var(--line); }
.stats > div:last-child { border-right: 0; }
.stats b { display: block; font-size: 17px; font-weight: 800; color: var(--text); font-variant-numeric: tabular-nums; }
.stats span { font-size: 10px; text-transform: uppercase; letter-spacing: 0.1em; color: var(--muted); }

.controls { padding: 13px 18px 14px; border-bottom: 1px solid var(--line); }
.toggles { display: grid; grid-template-columns: 1fr 1fr; gap: 9px 12px; }
.switch {
  display: flex; align-items: center; gap: 8px; font-size: 12px; color: #cfd6e0;
  cursor: pointer; user-select: none;
}
.switch input { position: absolute; opacity: 0; pointer-events: none; }
.switch .track {
  width: 30px; height: 17px; border-radius: 999px; background: #2b323d;
  border: 1px solid rgba(255,255,255,0.1); position: relative; flex: none;
  transition: background 0.16s ease, border-color 0.16s ease;
}
.switch .track::after {
  content: ""; position: absolute; width: 11px; height: 11px; border-radius: 50%;
  top: 2px; left: 2px; background: #9aa5b5; transition: transform 0.16s ease, background 0.16s ease;
}
.switch input:checked + .track { background: rgba(255, 180, 84, 0.28); border-color: rgba(255, 180, 84, 0.6); }
.switch input:checked + .track::after { transform: translateX(13px); background: var(--accent); }

.slider { margin-top: 13px; }
.slider-label { display: flex; justify-content: space-between; font-size: 11.5px; color: #cfd6e0; margin-bottom: 6px; }
.slider-label output { color: var(--accent); font-variant-numeric: tabular-nums; }
input[type="range"] {
  -webkit-appearance: none; appearance: none; width: 100%; height: 4px; border-radius: 999px;
  background: #2b323d; outline: none;
}
input[type="range"]::-webkit-slider-thumb {
  -webkit-appearance: none; appearance: none; width: 14px; height: 14px; border-radius: 50%;
  background: var(--accent); cursor: pointer; border: 2px solid #1a1e25; box-shadow: 0 0 0 1px rgba(255,180,84,0.5);
}
input[type="range"]::-moz-range-thumb {
  width: 12px; height: 12px; border-radius: 50%; background: var(--accent); cursor: pointer; border: 2px solid #1a1e25;
}

.slot-head {
  display: flex; align-items: center; justify-content: space-between;
  padding: 12px 18px 8px; font-size: 10.5px; letter-spacing: 0.12em;
  text-transform: uppercase; color: var(--muted); font-weight: 700;
}
.slot-head button {
  background: rgba(255,255,255,0.06); color: #cfd6e0; border: 1px solid var(--line);
  border-radius: 7px; padding: 4px 9px; font-size: 10.5px; cursor: pointer;
  letter-spacing: 0.02em; text-transform: none; font-weight: 600;
}
.slot-head button:hover { background: rgba(255,255,255,0.12); }

#slots { flex: 1; overflow-y: auto; padding: 0 12px 12px; scrollbar-width: thin; scrollbar-color: #3a4250 transparent; }
#slots::-webkit-scrollbar { width: 6px; }
#slots::-webkit-scrollbar-thumb { background: #3a4250; border-radius: 3px; }

.slot {
  background: rgba(255,255,255,0.032); border: 1px solid var(--line);
  border-radius: 11px; padding: 10px 11px 11px; margin-bottom: 8px;
  transition: border-color 0.15s ease, background 0.15s ease;
}
.slot:hover { border-color: rgba(255,255,255,0.14); background: rgba(255,255,255,0.045); }
.slot.off { opacity: 0.55; }
.slot.locked { background: linear-gradient(135deg, rgba(255,180,84,0.07), rgba(255,255,255,0.03)); }
.slot-top { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
.check { display: flex; align-items: center; gap: 9px; cursor: pointer; user-select: none; min-width: 0; }
.check input { position: absolute; opacity: 0; pointer-events: none; }
.check .box {
  width: 16px; height: 16px; border-radius: 4px; border: 1px solid rgba(255,255,255,0.22);
  background: rgba(0,0,0,0.25); flex: none; position: relative; transition: all 0.14s ease;
}
.check input:checked + .box { background: var(--accent); border-color: var(--accent); }
.check input:checked + .box::after {
  content: ""; position: absolute; left: 4.5px; top: 1px; width: 4px; height: 8px;
  border: solid #191307; border-width: 0 2px 2px 0; transform: rotate(42deg);
}
.check input:disabled + .box { opacity: 0.8; cursor: default; }
.check .name { font-size: 12.5px; font-weight: 650; color: #e6ebf2; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.tris { font-size: 10.5px; color: var(--muted); font-variant-numeric: tabular-nums; flex: none; }
.slot-bottom { display: flex; gap: 7px; margin-top: 9px; align-items: center; }
.slot select {
  flex: 1; min-width: 0; background: #161a21; color: #dfe5ee;
  border: 1px solid rgba(255,255,255,0.12); border-radius: 7px;
  padding: 5px 7px; font-size: 11.5px; outline: none; cursor: pointer;
}
.slot select:focus { border-color: rgba(255,180,84,0.55); }
.slot .texbadge {
  font-size: 9.5px; color: var(--green); border: 1px solid rgba(95,224,160,0.25);
  background: rgba(95,224,160,0.07); padding: 3px 6px; border-radius: 5px; flex: none;
  font-variant-numeric: tabular-nums;
}

footer {
  display: flex; justify-content: space-between; gap: 8px; align-items: center;
  padding: 10px 18px 12px; border-top: 1px solid var(--line);
  font-size: 10.5px; color: var(--muted);
}
#activeInfo { color: #a9b4c4; text-align: right; }

#loading {
  position: fixed; inset: 0; z-index: 50; display: flex; align-items: center; justify-content: center;
  gap: 12px; background: rgba(11,13,17,0.92); color: #dfe5ee; font-size: 13px;
  transition: opacity 0.3s ease;
}
#loading.hidden { opacity: 0; pointer-events: none; }
.spinner {
  width: 18px; height: 18px; border-radius: 50%;
  border: 2px solid rgba(255,255,255,0.16); border-top-color: var(--accent);
  animation: spin 0.8s linear infinite;
}
@keyframes spin { to { transform: rotate(360deg); } }

@media (max-width: 760px) {
  #panel { top: auto; left: 10px; right: 10px; bottom: 10px; width: auto; max-height: 46vh; }
  .brand { padding: 12px 14px 10px; }
  .brand .sub { display: none; }
  .brand h1 { font-size: 20px; }
  .stats { display: none; }
  #vignette { display: none; }
}
"""


VIEWER_JS = r"""/* Blood Strike AK-47 (gun_id 40) — standalone WebGL2 asset viewer */
(function () {
  'use strict';

  const CFG = window.AK_CONFIG;
  const PARTS = window.AK_PARTS;
  const TEXSRC = window.AK_TEXTURES || {};
  if (!CFG || !PARTS) { document.getElementById('loadingText').textContent = 'Missing data files'; return; }

  const canvas = document.getElementById('gl');
  const gl = canvas.getContext('webgl2', { alpha: true, antialias: true, premultipliedAlpha: false });
  if (!gl) {
    document.getElementById('loadingText').textContent = 'WebGL2 is required to view this model.';
    return;
  }

  // ------------------------------------------------------------------ math
  function mat4Perspective(fovy, aspect, near, far) {
    const f = 1 / Math.tan(fovy / 2), nf = 1 / (near - far);
    return new Float32Array([
      f / aspect, 0, 0, 0,
      0, f, 0, 0,
      0, 0, (far + near) * nf, -1,
      0, 0, 2 * far * near * nf, 0
    ]);
  }
  function lookAt(eye, center, up) {
    let zx = eye[0] - center[0], zy = eye[1] - center[1], zz = eye[2] - center[2];
    let l = Math.hypot(zx, zy, zz); zx /= l; zy /= l; zz /= l;
    let xx = up[1] * zz - up[2] * zy, xy = up[2] * zx - up[0] * zz, xz = up[0] * zy - up[1] * zx;
    l = Math.hypot(xx, xy, xz); xx /= l; xy /= l; xz /= l;
    const yx = zy * xz - zz * xy, yy = zz * xx - zx * xz, yz = zx * xy - zy * xx;
    return new Float32Array([
      xx, yx, zx, 0,
      xy, yy, zy, 0,
      xz, yz, zz, 0,
      -(xx * eye[0] + xy * eye[1] + xz * eye[2]),
      -(yx * eye[0] + yy * eye[1] + yz * eye[2]),
      -(zx * eye[0] + zy * eye[1] + zz * eye[2]),
      1
    ]);
  }

  // ------------------------------------------------------------------ shaders
  const VERT = `#version 300 es
precision highp float;
layout(location=0) in vec3 aPos;
layout(location=1) in vec3 aNormal;
layout(location=2) in vec2 aUV;
uniform mat4 uProj;
uniform mat4 uView;
uniform vec3 uOffset;
out vec3 vPos;
out vec3 vNormal;
out vec2 vUV;
void main() {
  vec3 wp = aPos + uOffset;
  vPos = wp;
  vNormal = aNormal;
  vUV = aUV;
  gl_Position = uProj * uView * vec4(wp, 1.0);
}`;

  const FRAG = `#version 300 es
precision highp float;
in vec3 vPos;
in vec3 vNormal;
in vec2 vUV;
uniform sampler2D uBase;
uniform sampler2D uNormalMap;
uniform sampler2D uMix;
uniform vec3 uCam;
uniform int uUseNormalMap;
out vec4 outColor;

void main() {
  vec3 albedo = texture(uBase, vUV).rgb;
  albedo = pow(albedo, vec3(2.2));
  vec3 ntex = texture(uNormalMap, vUV).rgb;
  // Normal maps in this game pack are encoded as G/B = tangent XY, R = cavity/AO.
  if (uUseNormalMap == 1) albedo *= mix(0.72, 1.0, ntex.r);
  vec3 N = normalize(vNormal);
  if (!gl_FrontFacing) N = -N;

  if (uUseNormalMap == 1) {
    float nx = (ntex.g * 2.0 - 1.0) * 1.55;
    float ny = (ntex.b * 2.0 - 1.0) * 1.55;
    float nz = sqrt(max(1.0 - nx * nx - ny * ny, 0.08));
    vec3 nm = normalize(vec3(nx, ny, nz));
    vec3 dp1 = dFdx(vPos), dp2 = dFdy(vPos);
    vec2 duv1 = dFdx(vUV), duv2 = dFdy(vUV);
    vec3 dp2perp = cross(dp2, N);
    vec3 dp1perp = cross(N, dp1);
    vec3 T = dp2perp * duv1.x + dp1perp * duv2.x;
    vec3 B = dp2perp * duv1.y + dp1perp * duv2.y;
    float invmax = inversesqrt(max(dot(T, T), dot(B, B)) + 1e-12);
    mat3 TBN = mat3(T * invmax, B * invmax, N);
    N = normalize(TBN * nm);
  }

  vec3 V = normalize(uCam - vPos);
  vec3 L1 = normalize(vec3(-0.45, 0.82, 0.55));
  vec3 L2 = normalize(vec3(0.72, 0.32, -0.55));
  vec3 L3 = normalize(vec3(0.1, -0.65, 0.35));
  float d1 = max(dot(N, L1), 0.0);
  float d2 = max(dot(N, L2), 0.0);
  float d3 = max(dot(N, L3), 0.0);
  float diff = 0.26 + 0.92 * d1 + 0.28 * d2 + 0.12 * d3;

  vec3 H = normalize(L1 + V);
  float spec = pow(max(dot(N, H), 0.0), 42.0) * 0.5;

  vec3 mixc = texture(uMix, vUV).rgb;
  float gloss = mix(0.55, 1.35, clamp(mixc.g, 0.0, 1.0));

  vec3 col = albedo * diff + vec3(spec * gloss);
  float rim = pow(1.0 - max(dot(N, V), 0.0), 3.0);
  col += vec3(0.28, 0.35, 0.46) * rim * 0.28;

  col *= 1.22;
  col = col / (col + vec3(1.0));
  col = pow(col, vec3(1.0 / 2.2));
  outColor = vec4(col, 1.0);
}`;

  const VERT_WIRE = `#version 300 es
precision highp float;
layout(location=0) in vec3 aPos;
uniform mat4 uProj;
uniform mat4 uView;
uniform vec3 uOffset;
void main() {
  gl_Position = uProj * uView * vec4(aPos + uOffset, 1.0);
}`;

  const FRAG_WIRE = `#version 300 es
precision highp float;
out vec4 outColor;
void main() { outColor = vec4(0.95, 0.72, 0.44, 0.55); }`;

  function compile(type, src) {
    const s = gl.createShader(type);
    gl.shaderSource(s, src); gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) {
      console.error('Shader error:', gl.getShaderInfoLog(s));
    }
    return s;
  }
  function program(vs, fs) {
    const p = gl.createProgram();
    gl.attachShader(p, compile(gl.VERTEX_SHADER, vs));
    gl.attachShader(p, compile(gl.FRAGMENT_SHADER, fs));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) console.error('Link error:', gl.getProgramInfoLog(p));
    return p;
  }
  const prog = program(VERT, FRAG);
  const progWire = program(VERT_WIRE, FRAG_WIRE);
  const U = {
    proj: gl.getUniformLocation(prog, 'uProj'), view: gl.getUniformLocation(prog, 'uView'),
    offset: gl.getUniformLocation(prog, 'uOffset'), cam: gl.getUniformLocation(prog, 'uCam'),
    base: gl.getUniformLocation(prog, 'uBase'), normal: gl.getUniformLocation(prog, 'uNormalMap'),
    mix: gl.getUniformLocation(prog, 'uMix'), useNormal: gl.getUniformLocation(prog, 'uUseNormalMap')
  };
  const UW = {
    proj: gl.getUniformLocation(progWire, 'uProj'), view: gl.getUniformLocation(progWire, 'uView'),
    offset: gl.getUniformLocation(progWire, 'uOffset')
  };

  // ------------------------------------------------------------------ textures
  const SOURCE_TEX = {};
  for (const name of Object.keys(TEXSRC)) SOURCE_TEX[name] = new Image();
  const GLTEX = {};
  const MAX_ANISO = gl.getExtension('EXT_texture_filter_anisotropic');
  let texLoaded = 0;

  function loadImage(name) {
    return new Promise((resolve) => {
      const img = SOURCE_TEX[name];
      img.onload = () => resolve(img);
      img.onerror = () => resolve(null);
      img.src = TEXSRC[name];
    });
  }
  function createGLTexture(img) {
    const t = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, t);
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, img);
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    if (MAX_ANISO) {
      const ext = gl.getExtension('EXT_texture_filter_anisotropic');
      const max = gl.getParameter(ext.MAX_TEXTURE_MAX_ANISOTROPY_EXT);
      gl.texParameterf(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT, Math.min(8, max));
    }
    return t;
  }
  let whiteTex, flatNormalTex;
  function initFallbackTextures() {
    whiteTex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, whiteTex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([78, 82, 92, 255]));
    flatNormalTex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, flatNormalTex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([128, 128, 255, 255]));
  }

  // ------------------------------------------------------------------ geometry
  const MESH_CACHE = {};
  function buildMesh(key) {
    if (MESH_CACHE[key]) return MESH_CACHE[key];
    const p = PARTS[key];
    if (!p || !p.vbo || !p.vbo.length) return null;
    const vbo = new Float32Array(p.vbo);
    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    const vb = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, vb);
    gl.bufferData(gl.ARRAY_BUFFER, vbo, gl.STATIC_DRAW);
    const stride = 8 * 4;
    gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, stride, 0);
    gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 3, gl.FLOAT, false, stride, 12);
    gl.enableVertexAttribArray(2); gl.vertexAttribPointer(2, 2, gl.FLOAT, false, stride, 24);
    const rawGroups = (p.groups && p.groups.length) ? p.groups : [{ idx: p.idx || [], textures: p.textures || {} }];
    const groups = [];
    let total = 0, totalWire = 0;
    for (const g of rawGroups) {
      if (!g.idx || !g.idx.length) continue;
      const idx = new Uint16Array(g.idx);
      const ib = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ib);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, idx, gl.STATIC_DRAW);
      const wire = new Uint16Array(g.idx.length * 2);
      let w = 0;
      for (let i = 0; i < g.idx.length; i += 3) {
        const a = g.idx[i], b = g.idx[i + 1], c = g.idx[i + 2];
        wire[w++] = a; wire[w++] = b; wire[w++] = b; wire[w++] = c; wire[w++] = c; wire[w++] = a;
      }
      const wb = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, wb);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, wire, gl.STATIC_DRAW);
      groups.push({ ib, wb, count: idx.length, wireCount: wire.length, textures: g.textures || {} });
      total += idx.length; totalWire += wire.length;
    }
    gl.bindVertexArray(null);
    if (!groups.length) return null;
    const rec = { vao, groups, count: total, wireCount: totalWire };
    MESH_CACHE[key] = rec;
    return rec;
  }

  // ------------------------------------------------------------------ state / UI
  const state = {
    selected: {}, enabled: {},
    autoRotate: false, normalMap: true, wireframe: false, explode: 0,
    yaw: -1.35, pitch: 0.18, dist: 1.45,
    target: [0, -0.065, 0.19],
    dragging: false, lastX: 0, lastY: 0
  };
  function getPanelInset() {
    const panel = document.getElementById('panel');
    const r = panel.getBoundingClientRect();
    const cw = canvas.clientWidth || 1, ch = canvas.clientHeight || 1;
    if (r.width >= cw * 0.8) return { right: 0, bottom: Math.min(ch, Math.max(0, ch - r.top)) };
    return { right: Math.min(cw * 0.6, Math.max(0, cw - r.left)), bottom: 0 };
  }
  function fitDistance() {
    const cw = Math.max(1, canvas.clientWidth), ch = Math.max(1, canvas.clientHeight);
    const inset = getPanelInset();
    const vfov = 34 * Math.PI / 180;
    const tanV = Math.tan(vfov / 2);
    const availW = Math.max(180, cw - inset.right), availH = Math.max(180, ch - inset.bottom);
    const distH = 0.53 / (tanV * (availW / ch));
    const distV = 0.24 / (tanV * (availH / ch));
    return Math.max(0.85, Math.max(distH, distV));
  }
  function resetView() {
    state.yaw = -1.35; state.pitch = 0.18;
    state.target = [0, -0.065, 0.19];
    state.dist = fitDistance();
  }
  const EXPLODE = {
    receiver: [0, 0, 0],
    barrel: [0, 0, 0.18],
    mag: [0, -0.16, 0.04],
    grip: [0, -0.11, -0.03],
    stock: [0, 0.01, -0.18],
    sight: [0, 0.13, 0.02],
    bolt: [-0.14, 0, 0.04],
    optic: [0, 0.16, 0.03]
  };
  const slotMap = {};
  const slotsEl = document.getElementById('slots');
  const partIndex = {};
  for (const slot of CFG.slots) {
    slotMap[slot.id] = slot;
    state.selected[slot.id] = slot.default || (slot.parts[0] && slot.parts[0].key);
    state.enabled[slot.id] = true;
    for (const p of slot.parts) partIndex[p.key] = p;
  }
  const lockedSlots = { receiver: true };

  function fmtNum(n) { return n.toLocaleString('en-US'); }

  function updateStats() {
    let parts = 0, tris = 0;
    for (const slot of CFG.slots) {
      if (!state.enabled[slot.id]) continue;
      const p = PARTS[state.selected[slot.id]];
      if (p && p.tris) { parts++; tris += p.tris; }
    }
    document.getElementById('statParts').textContent = parts;
    document.getElementById('statTris').textContent = fmtNum(tris);
    document.getElementById('statTex').textContent = Object.keys(GLTEX).length;
    const sel = state.selected;
    document.getElementById('activeInfo').textContent = (sel.barrel || '').replace('AKv1_H_', '') + ' · ' + (sel.stock || '');
  }

  function buildUI() {
    for (const slot of CFG.slots) {
      const card = document.createElement('div');
      card.className = 'slot' + (lockedSlots[slot.id] ? ' locked' : '');
      const locked = !!lockedSlots[slot.id];

      const top = document.createElement('div');
      top.className = 'slot-top';
      const check = document.createElement('label');
      check.className = 'check';
      const cb = document.createElement('input');
      cb.type = 'checkbox'; cb.checked = true; cb.disabled = locked;
      const box = document.createElement('span'); box.className = 'box';
      const nm = document.createElement('span'); nm.className = 'name'; nm.textContent = slot.label;
      check.append(cb, box, nm);
      const tris = document.createElement('span'); tris.className = 'tris';
      top.append(check, tris);
      card.append(top);

      const bottom = document.createElement('div');
      bottom.className = 'slot-bottom';
      const sel = document.createElement('select');
      for (const p of slot.parts) {
        const o = document.createElement('option');
        o.value = p.key; o.textContent = p.label;
        sel.append(o);
      }
      sel.value = state.selected[slot.id];
      const badge = document.createElement('span'); badge.className = 'texbadge';
      bottom.append(sel, badge);
      card.append(bottom);

      function refreshCard() {
        const p = PARTS[state.selected[slot.id]];
        top.querySelector('.tris').textContent = fmtNum(p.tris) + ' tris';
        const t = p.textures || {};
        const n = [t.base, t.normal, t.mix].filter(Boolean).length;
        badge.textContent = n + ' tex';
        badge.title = [t.base, t.normal, t.mix].filter(Boolean).join('\n');
        card.classList.toggle('off', !state.enabled[slot.id]);
      }
      cb.addEventListener('change', () => {
        state.enabled[slot.id] = cb.checked;
        refreshCard(); updateStats();
      });
      sel.addEventListener('change', () => {
        state.selected[slot.id] = sel.value;
        refreshCard(); updateStats();
      });
      refreshCard();
      slotsEl.append(card);
    }
  }

  // ------------------------------------------------------------------ controls
  const autoRotateEl = document.getElementById('autoRotate');
  const normalEl = document.getElementById('normalToggle');
  const wireEl = document.getElementById('wireToggle');
  const explodeEl = document.getElementById('explode');
  const explodeOut = document.getElementById('explodeOut');
  autoRotateEl.checked = state.autoRotate;
  autoRotateEl.addEventListener('change', () => state.autoRotate = autoRotateEl.checked);
  normalEl.addEventListener('change', () => state.normalMap = normalEl.checked);
  wireEl.addEventListener('change', () => state.wireframe = wireEl.checked);
  explodeEl.addEventListener('input', () => {
    state.explode = parseInt(explodeEl.value, 10) / 100;
    explodeOut.textContent = explodeEl.value + '%';
  });
  document.getElementById('resetView').addEventListener('click', () => { resetView(); explodeEl.value = 0; state.explode = 0; explodeOut.textContent = '0%'; });

  canvas.addEventListener('pointerdown', (e) => {
    state.dragging = true; state.lastX = e.clientX; state.lastY = e.clientY;
    canvas.setPointerCapture(e.pointerId);
  });
  canvas.addEventListener('pointermove', (e) => {
    if (!state.dragging) return;
    const dx = e.clientX - state.lastX, dy = e.clientY - state.lastY;
    state.lastX = e.clientX; state.lastY = e.clientY;
    state.yaw -= dx * 0.0075;
    state.pitch = Math.max(-1.35, Math.min(1.35, state.pitch + dy * 0.006));
  });
  function endDrag(e) {
    if (!state.dragging) return;
    state.dragging = false;
    try { canvas.releasePointerCapture(e.pointerId); } catch (_) {}
  }
  canvas.addEventListener('pointerup', endDrag);
  canvas.addEventListener('pointercancel', endDrag);
  canvas.addEventListener('wheel', (e) => {
    e.preventDefault();
    state.dist = Math.max(0.45, Math.min(4.5, state.dist * Math.exp(e.deltaY * 0.001)));
  }, { passive: false });
  canvas.addEventListener('dblclick', resetView);

  // ------------------------------------------------------------------ render
  function resize() {
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.floor(canvas.clientWidth * dpr), h = Math.floor(canvas.clientHeight * dpr);
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w; canvas.height = h;
    }
  }

  let lastT = 0;
  function frame(t) {
    const dt = Math.min(0.05, (t - lastT) / 1000 || 0);
    lastT = t;
    if (state.autoRotate && !state.dragging) state.yaw += dt * 0.18;
    draw();
    requestAnimationFrame(frame);
  }

  function draw() {
    resize();
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.DEPTH_TEST);
    gl.depthFunc(gl.LEQUAL);
    gl.disable(gl.CULL_FACE);
    gl.frontFace(gl.CW);
    if (state.wireframe) {
      gl.enable(gl.POLYGON_OFFSET_FILL);
      gl.polygonOffset(1.0, 1.0);
    }

    const aspect = canvas.width / Math.max(1, canvas.height);
    const proj = mat4Perspective(34 * Math.PI / 180, aspect, 0.02, 20);
    const inset = getPanelInset();
    proj[8] = inset.right / Math.max(1, canvas.clientWidth);
    proj[9] = -inset.bottom / Math.max(1, canvas.clientHeight);
    const cp = Math.cos(state.pitch), sp = Math.sin(state.pitch);
    const eye = [
      state.target[0] + state.dist * cp * Math.sin(state.yaw),
      state.target[1] + state.dist * sp,
      state.target[2] + state.dist * cp * Math.cos(state.yaw)
    ];
    const view = lookAt(eye, state.target, [0, 1, 0]);

    gl.useProgram(prog);
    gl.uniformMatrix4fv(U.proj, false, proj);
    gl.uniformMatrix4fv(U.view, false, view);
    gl.uniform3f(U.cam, eye[0], eye[1], eye[2]);
    gl.uniform1i(U.base, 0);
    gl.uniform1i(U.normal, 1);
    gl.uniform1i(U.mix, 2);
    gl.uniform1i(U.useNormal, state.normalMap ? 1 : 0);

    const pending = [];
    for (const slot of CFG.slots) {
      if (!state.enabled[slot.id]) continue;
      const key = state.selected[slot.id];
      const part = PARTS[key];
      if (!part) continue;
      const mesh = buildMesh(key);
      if (!mesh) continue;
      const dir = EXPLODE[slot.id] || [0, 0, 0];
      gl.uniform3f(U.offset, dir[0] * state.explode, dir[1] * state.explode, dir[2] * state.explode);

      gl.bindVertexArray(mesh.vao);
      for (const g of mesh.groups) {
        const t = g.textures || {};
        const texBase = GLTEX[t.base] || whiteTex;
        const texNormal = GLTEX[t.normal] || flatNormalTex;
        const texMix = GLTEX[t.mix] || whiteTex;
        gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, texBase);
        gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, texNormal);
        gl.activeTexture(gl.TEXTURE2); gl.bindTexture(gl.TEXTURE_2D, texMix);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, g.ib);
        gl.drawElements(gl.TRIANGLES, g.count, gl.UNSIGNED_SHORT, 0);
      }
      if (state.wireframe) pending.push({ mesh, offset: [dir[0] * state.explode, dir[1] * state.explode, dir[2] * state.explode] });
    }

    if (state.wireframe && pending.length) {
      gl.disable(gl.POLYGON_OFFSET_FILL);
      gl.useProgram(progWire);
      gl.uniformMatrix4fv(UW.proj, false, proj);
      gl.uniformMatrix4fv(UW.view, false, view);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);
      for (const item of pending) {
        gl.uniform3f(UW.offset, item.offset[0], item.offset[1], item.offset[2]);
        gl.bindVertexArray(item.mesh.vao);
        for (const g of item.mesh.groups) {
          gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, g.wb);
          gl.drawElements(gl.LINES, g.wireCount, gl.UNSIGNED_SHORT, 0);
        }
      }
      gl.depthMask(true);
      gl.disable(gl.BLEND);
    }
    gl.bindVertexArray(null);
  }

  // ------------------------------------------------------------------ boot
  async function boot() {
    buildUI();
    initFallbackTextures();
    resetView();
    const names = Object.keys(TEXSRC);
    const loadEl = document.getElementById('loadingText');
    let done = 0;
    await Promise.all(names.map(async (name) => {
      const img = await loadImage(name);
      if (img) GLTEX[name] = createGLTexture(img);
      done++;
      if (loadEl) loadEl.textContent = `Decoding textures… ${done}/${names.length}`;
    }));
    updateStats();
    document.getElementById('loading').classList.add('hidden');
    requestAnimationFrame(frame);
  }
  boot();

  // expose for debugging / programmatic control
  window.AK_VIEWER = { state, resetView };
})();
"""


VIEWER_README_TEMPLATE = r"""# Blood Strike — AK-47 (gun_id 40) Extracted Asset Viewer

Standalone, offline WebGL2 viewer for the base AK-47, its modular attachments, and all {optics} AK-47 optics/scopes.

## Run

Open `index.html` directly in a modern browser for offline viewing.

For public/shared testing, publish this folder with the `bsdata` helper from the repository root (it starts a static server plus a Cloudflare Quick Tunnel and prints a public HTTPS URL):

```bash
python3 -m bsdata serve --viewer ak47_viewer
```

WebGL2 is required. For implementation details and full build instructions, see `bsdata/README.md`.

## What was extracted

- **Base AK-47** (`AR01v13`, `gun_id 40`): {base_parts} parts — receiver, 5 barrels/handguards, 3 magazines, pistol grip, 4 stocks, rear sight, bolt carrier.
  - Receiver uses shared `Effect/Effect_com/ytwf/AKv2_H_P4v1`.
  - All modular alternatives are available in the viewer dropdowns and in `assets/meshes`.
- **Optics/scopes** (`Character/Weaponry/AR/AKv19`): {optics} optics plus "None (iron sights)".
  - Includes shared optics `Sight_H_P8v40` (Barrettv2) and `Sight_H_P8v59` (AR01v12 / SVD).
  - Painted material submeshes are kept; emissive reticle/glass overlay quads are skipped.
- **Textures**: {textures} lossless PNGs in `assets/textures`, decoded from ASTC.
- **Meshes**: {obj_files} OBJ + MTL pairs in `assets/meshes` ({base_parts} base + {optics} optics).
- **Offline viewer data**: `data/parts.js` and `data/textures.js` (textures embedded as JPEG data URLs).
- **Manifest**: `manifest.json` with part/optic metadata, bboxes, material/texture names, and notes.

## Why the XAPK was incomplete

The supplied XAPK only includes the base MPK payload. The high-poly AK-47 parts and most optics are streamed as patch assets and were missing from the XAPK.

They were downloaded from the official Blood Strike patch CDN:

- Patch metadata: `https://g83naxx1ena.update.easebar.com/pl/spike_patchmd5_android_astc_512_py3.txt` and `spike_cloud_res.txt`
- Current resolved patch version: `{patch_version}`
- Asset base: `https://g83naxx1ena.gph.easebar.com/{patch_version}/`
- Sections used: `common` (meshes, materials) and `android_astc_512` (textures)
- Every downloaded file was verified against the patchlist MD5 and size, then decompressed (`ZZZ4`/LZ4) and ASTC textures decoded with `texture2ddecoder`.

## Viewer controls

- Drag = orbit, wheel/pinch = zoom, double-click or **Reset view** = reset camera
- Auto-rotate / Normal map / Wireframe toggles
- Exploded view slider
- Attachment/optic dropdowns and per-slot enable checkboxes

## Notes

- Missing optic mix textures fall back to the dark material color `[78, 82, 92]`.
- Mesh coordinates are in assembled weapon space.
- Previews: `preview_base.png` and `preview_scope_p8v40.png`.
"""


def write_viewer(out_dir, patch_version: str, stats: dict | None = None) -> None:
    """Write the standalone viewer files into ``out_dir``."""
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    (out / "index.html").write_text(VIEWER_HTML)
    (out / "style.css").write_text(VIEWER_CSS)
    (out / "viewer.js").write_text(VIEWER_JS)
    values = {
        "patch_version": patch_version,
        "base_parts": 16,
        "optics": 20,
        "textures": 129,
        "obj_files": 36,
    }
    if stats:
        values.update(stats)
    (out / "README.md").write_text(
        VIEWER_README_TEMPLATE.format(**values)
    )
