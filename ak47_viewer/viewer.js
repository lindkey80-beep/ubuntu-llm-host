/* Blood Strike AK-47 (gun_id 40) — standalone WebGL2 asset viewer */
(function () {
  'use strict';

  const CFG = window.AK_CONFIG;
  const PARTS = window.AK_PARTS;
  const HANDS = window.AK_HANDS || null;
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

  // row-vector 3x4 matrix helpers (same convention as game skeleton/skin data)
  function mCompose(a, b) {
    const o = new Float32Array(12);
    for (let i = 0; i < 3; i++) {
      for (let j = 0; j < 3; j++) {
        o[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j];
      }
      o[9 + i] = a[9] * b[i] + a[10] * b[3 + i] + a[11] * b[6 + i] + b[9 + i];
    }
    return o;
  }
  function qToMat(q, tx, ty, tz, out, o) {
    const x = q[0], y = q[1], z = q[2], w = q[3];
    out[o] = 1 - 2 * (y * y + z * z);
    out[o + 1] = 2 * (x * y + z * w);
    out[o + 2] = 2 * (x * z - y * w);
    out[o + 3] = 2 * (x * y - z * w);
    out[o + 4] = 1 - 2 * (x * x + z * z);
    out[o + 5] = 2 * (y * z + x * w);
    out[o + 6] = 2 * (x * z + y * w);
    out[o + 7] = 2 * (y * z - x * w);
    out[o + 8] = 1 - 2 * (x * x + y * y);
    out[o + 9] = tx; out[o + 10] = ty; out[o + 11] = tz;
  }
  function b64ToF32(s) {
    const bin = atob(s);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return new Float32Array(bytes.buffer);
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

  // ------------------------------------------------------------------ hands rig
  let HAND = null;
  function initHands() {
    if (!HANDS || !HANDS.vbo || !HANDS.vbo.length) return;
    const nodeCount = HANDS.skeleton.names.length;
    const rest = new Float32Array(HANDS.skeleton.rest);
    const parents = HANDS.skeleton.parents;
    const boneNames = HANDS.bones.map(b => b.name);
    const nameToNode = {};
    HANDS.skeleton.names.forEach((n, i) => { nameToNode[n] = i; });
    const bones = HANDS.bones.map(b => ({
      node: nameToNode[b.name] >= 0 ? nameToNode[b.name] : 0,
      invBind: new Float32Array(b.inverse_bind)
    }));
    const anims = {};
    for (const [name, a] of Object.entries(HANDS.animations || {})) {
      anims[name] = {
        label: a.label, fps: a.fps, frames: a.frames, duration: a.duration,
        tracks: a.tracks, data: b64ToF32(a.data)
      };
    }
    // CPU-skinned dynamic VBO + index buffer
    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    const vb = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, vb);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(HANDS.vbo.length), gl.DYNAMIC_DRAW);
    const stride = 8 * 4;
    gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, stride, 0);
    gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 3, gl.FLOAT, false, stride, 12);
    gl.enableVertexAttribArray(2); gl.vertexAttribPointer(2, 2, gl.FLOAT, false, stride, 24);
    const ib = gl.createBuffer();
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ib);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(HANDS.idx), gl.STATIC_DRAW);
    gl.bindVertexArray(null);
    HAND = {
      rest, parents, nodeCount, bones, anims,
      vc: HANDS.verts,
      restVbo: new Float32Array(HANDS.vbo),
      vbo: vb, vao, ib, idxCount: HANDS.idx.length,
      skinWeights: new Uint8Array(HANDS.skin_weights),
      skinBones: new Uint8Array(HANDS.skin_bones),
      textures: HANDS.textures || {},
      dyn: new Float32Array(HANDS.vbo.length),
      local: new Float32Array(nodeCount * 12),
      world: new Float32Array(nodeCount * 12),
      skinMats: [],
      center: [0.4, 0.8, -0.2], radius: 0.6
    };
  }
  function sampleHandPose(clipName, time) {
    const clip = HAND.anims[clipName];
    HAND.local.set(HAND.rest);
    if (!clip || !clip.frames) return;
    let ft = Math.max(0, time * clip.fps);
    let f0, f1, frac;
    if (clip.frames <= 1) { f0 = f1 = 0; frac = 0; }
    else {
      const maxF = clip.frames - 1;
      if (ft >= maxF) { f0 = f1 = maxF; frac = 0; }
      else { f0 = Math.floor(ft); f1 = f0 + 1; frac = ft - f0; }
    }
    const nT = clip.tracks.length, d = clip.data;
    for (let t = 0; t < nT; t++) {
      const node = clip.tracks[t];
      if (node < 0) continue;
      const o0 = (f0 * nT + t) * 7, o1 = (f1 * nT + t) * 7;
      let x0 = d[o0], y0 = d[o0 + 1], z0 = d[o0 + 2], w0 = d[o0 + 3];
      let x1 = d[o1], y1 = d[o1 + 1], z1 = d[o1 + 2], w1 = d[o1 + 3];
      let dot = x0 * x1 + y0 * y1 + z0 * z1 + w0 * w1;
      if (dot < 0) { x1 = -x1; y1 = -y1; z1 = -z1; w1 = -w1; dot = -dot; }
      let qx, qy, qz, qw;
      if (dot > 0.9995 || frac === 0) {
        qx = x0 + (x1 - x0) * frac; qy = y0 + (y1 - y0) * frac;
        qz = z0 + (z1 - z0) * frac; qw = w0 + (w1 - w0) * frac;
      } else {
        const th = Math.acos(Math.min(1, dot)), s = Math.sin(th);
        const a = Math.sin((1 - frac) * th) / s, b = Math.sin(frac * th) / s;
        qx = x0 * a + x1 * b; qy = y0 * a + y1 * b;
        qz = z0 * a + z1 * b; qw = w0 * a + w1 * b;
      }
      const ql = Math.hypot(qx, qy, qz, qw) || 1;
      qToMat([qx / ql, qy / ql, qz / ql, qw / ql],
        d[o0 + 4] + (d[o1 + 4] - d[o0 + 4]) * frac,
        d[o0 + 5] + (d[o1 + 5] - d[o0 + 5]) * frac,
        d[o0 + 6] + (d[o1 + 6] - d[o0 + 6]) * frac,
        HAND.local, node * 12);
    }
  }
  function skinHand() {
    const n = HAND.nodeCount, L = HAND.local, W = HAND.world;
    for (let i = 0; i < n; i++) {
      const o = i * 12, p = HAND.parents[i];
      if (p < 0) { for (let k = 0; k < 12; k++) W[o + k] = L[o + k]; }
      else {
        const po = p * 12;
        for (let r = 0; r < 3; r++) {
          const a0 = L[o + r * 3], a1 = L[o + r * 3 + 1], a2 = L[o + r * 3 + 2];
          W[o + r * 3] = a0 * W[po] + a1 * W[po + 3] + a2 * W[po + 6];
          W[o + r * 3 + 1] = a0 * W[po + 1] + a1 * W[po + 4] + a2 * W[po + 7];
          W[o + r * 3 + 2] = a0 * W[po + 2] + a1 * W[po + 5] + a2 * W[po + 8];
        }
        const t0 = L[o + 9], t1 = L[o + 10], t2 = L[o + 11];
        W[o + 9] = t0 * W[po] + t1 * W[po + 3] + t2 * W[po + 6] + W[po + 9];
        W[o + 10] = t0 * W[po + 1] + t1 * W[po + 4] + t2 * W[po + 7] + W[po + 10];
        W[o + 11] = t0 * W[po + 2] + t1 * W[po + 5] + t2 * W[po + 8] + W[po + 11];
      }
    }
    const mats = HAND.skinMats;
    for (let b = 0; b < HAND.bones.length; b++) {
      mats[b] = mCompose(HAND.bones[b].invBind, W.subarray(HAND.bones[b].node * 12, HAND.bones[b].node * 12 + 12));
    }
    const vc = HAND.vc, rest = HAND.restVbo, out = HAND.dyn;
    const sw = HAND.skinWeights, sb = HAND.skinBones;
    let minX = 1e9, minY = 1e9, minZ = 1e9, maxX = -1e9, maxY = -1e9, maxZ = -1e9;
    for (let i = 0; i < vc; i++) {
      const px = rest[i * 8], py = rest[i * 8 + 1], pz = rest[i * 8 + 2];
      let ox = 0, oy = 0, oz = 0;
      let nx = rest[i * 8 + 3], ny = rest[i * 8 + 4], nz = rest[i * 8 + 5];
      let tnx = 0, tny = 0, tnz = 0;
      for (let k = 0; k < 4; k++) {
        const w = sw[i * 4 + k];
        if (!w) continue;
        const wf = w / 255;
        const M = mats[sb[i * 4 + k]];
        ox += wf * (px * M[0] + py * M[3] + pz * M[6] + M[9]);
        oy += wf * (px * M[1] + py * M[4] + pz * M[7] + M[10]);
        oz += wf * (px * M[2] + py * M[5] + pz * M[8] + M[11]);
        tnx += wf * (nx * M[0] + ny * M[3] + nz * M[6]);
        tny += wf * (nx * M[1] + ny * M[4] + nz * M[7]);
        tnz += wf * (nx * M[2] + ny * M[5] + nz * M[8]);
      }
      const nl = Math.hypot(tnx, tny, tnz) || 1;
      const o = i * 8;
      out[o] = ox; out[o + 1] = oy; out[o + 2] = oz;
      out[o + 3] = tnx / nl; out[o + 4] = tny / nl; out[o + 5] = tnz / nl;
      out[o + 6] = rest[o + 6]; out[o + 7] = rest[o + 7];
      if (ox < minX) minX = ox; if (ox > maxX) maxX = ox;
      if (oy < minY) minY = oy; if (oy > maxY) maxY = oy;
      if (oz < minZ) minZ = oz; if (oz > maxZ) maxZ = oz;
    }
    HAND.center = [(minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2];
    HAND.radius = Math.max(maxX - minX, maxY - minY, maxZ - minZ) * 0.5 || 0.4;
    gl.bindBuffer(gl.ARRAY_BUFFER, HAND.vbo);
    gl.bufferSubData(gl.ARRAY_BUFFER, 0, out);
  }
  function handClipDuration() {
    if (!HAND) return 0;
    const c = HAND.anims[state.animName];
    return c ? c.duration : 0;
  }
  function selectHandAnim(name) {
    state.animName = name;
    state.animTime = 0;
    const sel = document.getElementById('handClip');
    if (sel) sel.value = name;
    window.AK_VIEWER && window.AK_VIEWER.state && (window.AK_VIEWER.state.animName = name);
  }

  // ------------------------------------------------------------------ state / UI
  const state = {
    mode: 'weapon',
    selected: {}, enabled: {},
    autoRotate: false, normalMap: true, wireframe: false, explode: 0,
    yaw: -1.35, pitch: 0.18, dist: 1.45,
    target: [0, -0.065, 0.19],
    handYaw: 0.45, handPitch: 0.1, handZoom: 1, handRotate: false,
    animName: HANDS && HANDS.default_animation ? HANDS.default_animation : '',
    animTime: 0, animPlaying: true, animLoop: true,
    dragging: false, lastX: 0, lastY: 0
  };
  initHands();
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
    if (state.mode === 'hands' && HANDS) {
      document.getElementById('statParts').textContent = '1';
      document.getElementById('statTris').textContent = fmtNum(HANDS.tris);
      document.getElementById('statTex').textContent = Object.keys(GLTEX).length;
      const a = state.animName.replace('AK47_1_', '');
      document.getElementById('activeInfo').textContent = 'FPS hands · ' + a;
      return;
    }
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
  document.getElementById('resetView').addEventListener('click', () => {
    resetView(); explodeEl.value = 0; state.explode = 0; explodeOut.textContent = '0%';
    state.handYaw = 0.45; state.handPitch = 0.1; state.handZoom = 1;
  });

  const handClipEl = document.getElementById('handClip');
  const animSeekEl = document.getElementById('animSeek');
  const animTimeEl = document.getElementById('animTime');
  const animPlayEl = document.getElementById('animPlay');
  const animLoopEl = document.getElementById('animLoop');
  const handRotateEl = document.getElementById('handRotate');
  if (HANDS && HAND) {
    for (const [name, a] of Object.entries(HAND.anims)) {
      const o = document.createElement('option');
      o.value = name; o.textContent = name.replace('AK47_1_', '');
      handClipEl.append(o);
    }
    handClipEl.value = state.animName;
    handClipEl.addEventListener('change', () => { selectHandAnim(handClipEl.value); updateStats(); });
    animSeekEl.addEventListener('input', () => {
      const dur = handClipDuration();
      state.animTime = dur * parseInt(animSeekEl.value, 10) / 1000;
      state.animPlaying = false; animPlayEl.checked = false;
    });
    animPlayEl.addEventListener('change', () => state.animPlaying = animPlayEl.checked);
    animLoopEl.addEventListener('change', () => state.animLoop = animLoopEl.checked);
    handRotateEl.addEventListener('change', () => state.handRotate = handRotateEl.checked);
  }
  function setMode(mode) {
    if (mode === 'hands' && !(HANDS && HAND)) return;
    state.mode = mode;
    document.getElementById('modeWeapon').classList.toggle('active', mode === 'weapon');
    document.getElementById('modeHands').classList.toggle('active', mode === 'hands');
    document.getElementById('weaponControls').style.display = mode === 'weapon' ? '' : 'none';
    document.getElementById('handControls').style.display = mode === 'hands' ? '' : 'none';
    document.getElementById('slotHead').style.display = mode === 'weapon' ? '' : 'none';
    document.getElementById('slots').style.display = mode === 'weapon' ? '' : 'none';
    updateStats();
  }
  document.getElementById('modeWeapon').addEventListener('click', () => setMode('weapon'));
  document.getElementById('modeHands').addEventListener('click', () => setMode('hands'));

  canvas.addEventListener('pointerdown', (e) => {
    state.dragging = true; state.lastX = e.clientX; state.lastY = e.clientY;
    canvas.setPointerCapture(e.pointerId);
  });
  canvas.addEventListener('pointermove', (e) => {
    if (!state.dragging) return;
    const dx = e.clientX - state.lastX, dy = e.clientY - state.lastY;
    state.lastX = e.clientX; state.lastY = e.clientY;
    if (state.mode === 'hands') {
      state.handYaw -= dx * 0.0075;
      state.handPitch = Math.max(-1.35, Math.min(1.35, state.handPitch + dy * 0.006));
    } else {
      state.yaw -= dx * 0.0075;
      state.pitch = Math.max(-1.35, Math.min(1.35, state.pitch + dy * 0.006));
    }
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
    if (state.mode === 'hands') {
      state.handZoom = Math.max(0.35, Math.min(3.5, state.handZoom * Math.exp(e.deltaY * 0.001)));
    } else {
      state.dist = Math.max(0.45, Math.min(4.5, state.dist * Math.exp(e.deltaY * 0.001)));
    }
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
    if (state.mode === 'hands') {
      if (state.animPlaying) {
        const dur = handClipDuration();
        state.animTime += dt;
        if (dur > 0 && state.animTime >= dur) {
          if (state.animLoop) state.animTime %= dur;
          else { state.animTime = dur; state.animPlaying = false; if (animPlayEl) animPlayEl.checked = false; }
        }
      }
      if (state.handRotate && !state.dragging) state.handYaw += dt * 0.35;
    } else if (state.autoRotate && !state.dragging) {
      state.yaw += dt * 0.18;
    }
    draw(dt);
    requestAnimationFrame(frame);
  }

  function draw(dt) {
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
    const handsMode = state.mode === 'hands' && HAND;
    if (handsMode) {
      sampleHandPose(state.animName, state.animTime);
      skinHand();
      if (animTimeEl) animTimeEl.textContent = state.animTime.toFixed(2) + 's';
      if (animSeekEl && document.activeElement !== animSeekEl) {
        const dur = handClipDuration();
        animSeekEl.value = dur > 0 ? Math.round(1000 * state.animTime / dur) : 0;
      }
    }
    const tgt = handsMode ? HAND.center : state.target;
    const yaw = handsMode ? state.handYaw : state.yaw;
    const pitch = handsMode ? state.handPitch : state.pitch;
    const dist = handsMode ? Math.max(0.22, HAND.radius * 2.35 * state.handZoom) : state.dist;
    const cp = Math.cos(pitch), sp = Math.sin(pitch);
    const eye = [
      tgt[0] + dist * cp * Math.sin(yaw),
      tgt[1] + dist * sp,
      tgt[2] + dist * cp * Math.cos(yaw)
    ];
    const view = lookAt(eye, tgt, [0, 1, 0]);

    gl.useProgram(prog);
    gl.uniformMatrix4fv(U.proj, false, proj);
    gl.uniformMatrix4fv(U.view, false, view);
    gl.uniform3f(U.cam, eye[0], eye[1], eye[2]);
    gl.uniform1i(U.base, 0);
    gl.uniform1i(U.normal, 1);
    gl.uniform1i(U.mix, 2);
    gl.uniform1i(U.useNormal, state.normalMap ? 1 : 0);
    gl.uniform3f(U.offset, 0, 0, 0);

    if (handsMode) {
      const ht = HAND.textures || {};
      const texBase = GLTEX[ht.base] || whiteTex;
      const texNormal = GLTEX[ht.normal] || flatNormalTex;
      const texMix = GLTEX[ht.mix] || whiteTex;
      gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, texBase);
      gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, texNormal);
      gl.activeTexture(gl.TEXTURE2); gl.bindTexture(gl.TEXTURE_2D, texMix);
      gl.bindVertexArray(HAND.vao);
      gl.drawElements(gl.TRIANGLES, HAND.idxCount, gl.UNSIGNED_SHORT, 0);
      gl.bindVertexArray(null);
      return;
    }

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
    if (HANDS && HAND && !state.animName) {
      const first = Object.keys(HAND.anims)[0];
      if (first) selectHandAnim(first);
    }
    if (HANDS && HAND) {
      document.getElementById('modeHands').textContent = 'Hands + Animation (' + Object.keys(HAND.anims).length + ')';
    }
    document.getElementById('loading').classList.add('hidden');
    requestAnimationFrame(frame);
  }
  boot();

  // expose for debugging / programmatic control
  window.AK_VIEWER = { state, resetView };
})();
