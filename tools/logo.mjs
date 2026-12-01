// Draws the CurseForge logo: a film-noir "Woogle" wordmark (original letterforms, greyscale),
// venetian-blind light, drop shadow and grain; the second "o" is a magnifying glass.
//   node logo.mjs  ->  ../art/woogle-wordmark-400.png (400x400 RGB PNG; the first CurseForge logo)
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const W = 400, H = 400, SS = 4; // supersampling per axis
const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");

// ---------------------------------------------------------------- letter shapes (inside tests)
const B = 228;           // baseline
const R = 23.5, T = 11;  // bowl centerline radius and stroke
const SR = 6;            // stem half-width
const CAP = B - 92;
const X0 = 21;

function segDist(px, py, ax, ay, bx, by) {
  const dx = bx - ax, dy = by - ay;
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(px - ax - t * dx, py - ay - t * dy);
}
const capsule = (ax, ay, bx, by, r) => (x, y) => segDist(x, y, ax, ay, bx, by) <= r;
const ring = (cx, cy, rr, t, mask) => (x, y) => {
  const d = Math.abs(Math.hypot(x - cx, y - cy) - rr);
  return d <= t / 2 && (!mask || mask(x - cx, y - cy));
};
const union = (...fs) => (x, y) => fs.some((f) => f(x, y));

const cy = B - 29;
const wX = X0;
const W_ = union(
  capsule(wX + 5, CAP + 6, wX + 21, B - 6, SR),
  capsule(wX + 21, B - 6, wX + 37, CAP + 34, SR),
  capsule(wX + 37, CAP + 34, wX + 53, B - 6, SR),
  capsule(wX + 53, B - 6, wX + 69, CAP + 6, SR),
);
const o1x = wX + 74 + 8 + 29;
const O1 = ring(o1x, cy, R, T);
const o2x = o1x + 66;
const hA = Math.PI * 0.3; // handle angle: down and to the right, clear of the "g"
const MAG = union(
  ring(o2x, cy, R, T),
  capsule(o2x + (R + 3) * Math.cos(hA), cy + (R + 3) * Math.sin(hA), o2x + (R + 13) * Math.cos(hA), cy + (R + 13) * Math.sin(hA), 4.5),
  capsule(o2x + (R + 13) * Math.cos(hA), cy + (R + 13) * Math.sin(hA), o2x + (R + 31) * Math.cos(hA), cy + (R + 31) * Math.sin(hA), 7.5),
);
const lens = (x, y) => Math.hypot(x - o2x, y - cy) < R - T / 2;
const gx = o2x + 66;
const G = union(
  ring(gx, cy, R, T),
  capsule(gx + R, cy - 22, gx + R, B + 18, T / 2),
  ring(gx, B + 18, R, T, (dx, dy) => dy >= 0 && Math.atan2(dy, dx) < Math.PI * 0.82),
);
const lx = gx + 29 + 8 + 6;
const L = capsule(lx, CAP + 6, lx, B - 6, SR);
const ex = lx + 6 + 8 + 29;
const E = union(
  ring(ex, cy, R, T, (dx, dy) => !(dy > 2 && dx > 0 && Math.atan2(dy, dx) < 0.95)),
  capsule(ex - R, cy, ex + R, cy, T / 2 - 0.5),
);
// letter shapes with their greyscale tone (a nod to a multi-coloured wordmark, in black and white)
const LETTERS = [[W_, 242], [O1, 196], [MAG, 228], [G, 172], [L, 214], [E, 186]];

// ---------------------------------------------------------------- light
// light through blinds from a window at the top left: slanted slats of light that fade
// along the beam and soften at their edges
const smooth = (a, b, v) => { const t = Math.max(0, Math.min(1, (v - a) / (b - a))); return t * t * (3 - 2 * t); };
const blinds = (x, y) => {
  const u = y - x * 0.36;                       // slats rise to the right
  const m = ((u % 30) + 30) % 30;
  const stripe = smooth(0, 3, m) * (1 - smooth(15, 18, m));
  const along = x * 0.55 + y * 0.83;            // distance along the beam
  const beam = 1 - smooth(90, 420, along);
  return stripe * beam;
};
let seed = 12345;
const rand = () => ((seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff);

// coverage maps
const N = W * H;
const cover = new Float32Array(N), tone = new Float32Array(N), lensCov = new Float32Array(N);
for (let y = 0; y < H; y++) {
  for (let x = 0; x < W; x++) {
    let c = 0, t = 0, ln = 0;
    for (let sy = 0; sy < SS; sy++) {
      for (let sx = 0; sx < SS; sx++) {
        const px = x + (sx + 0.5) / SS, py = y + (sy + 0.5) / SS;
        for (const [shape, tn] of LETTERS) if (shape(px, py)) { c++; t += tn; break; }
        if (lens(px, py)) ln++;
      }
    }
    const i = y * W + x;
    cover[i] = c / (SS * SS);
    tone[i] = c ? t / c : 0;
    lensCov[i] = ln / (SS * SS);
  }
}
// drop shadow: offset and box-blurred coverage
const SHX = 7, SHY = 9, BL = 4;
const shadow = new Float32Array(N);
for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
  const sx = x - SHX, sy = y - SHY;
  shadow[y * W + x] = sx >= 0 && sy >= 0 ? cover[sy * W + sx] : 0;
}
function blur(a) {
  const tmp = new Float32Array(N), out = new Float32Array(N);
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    let s = 0, n = 0;
    for (let k = -BL; k <= BL; k++) { const xx = x + k; if (xx >= 0 && xx < W) { s += a[y * W + xx]; n++; } }
    tmp[y * W + x] = s / n;
  }
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    let s = 0, n = 0;
    for (let k = -BL; k <= BL; k++) { const yy = y + k; if (yy >= 0 && yy < H) { s += tmp[yy * W + x]; n++; } }
    out[y * W + x] = s / n;
  }
  return out;
}
const shadowB = blur(shadow);

// ---------------------------------------------------------------- compose
const px = Buffer.alloc(N * 3);
const clamp = (v) => Math.max(0, Math.min(255, Math.round(v)));
for (let y = 0; y < H; y++) {
  for (let x = 0; x < W; x++) {
    const i = y * W + x;
    const light = blinds(x, y);
    const r2 = ((x - W / 2) ** 2 + (y - H / 2) ** 2) / ((W / 2) ** 2 * 2);
    const vignette = 1 - 0.6 * r2;
    let v = (15 + 48 * light) * vignette;                 // dark room with blind light
    v *= 1 - 0.75 * shadowB[i];                           // shadow of the letters
    v = v + (52 - v) * 0.22 * lensCov[i];                 // lens glass, slightly lighter
    const lt = tone[i] * (0.8 + 0.2 * light) * (0.92 + 0.08 * vignette);
    v = v * (1 - cover[i]) + lt * cover[i];
    // film frame
    const inset = Math.min(x, y, W - 1 - x, H - 1 - y);
    if (inset >= 12 && inset < 14) v = v * 0.4 + 120 * 0.6;
    v += (rand() - 0.5) * 12;                             // grain
    // faint warm tint, like an old print
    px[i * 3] = clamp(v * 1.03); px[i * 3 + 1] = clamp(v); px[i * 3 + 2] = clamp(v * 0.94);
  }
}
// lens glint
for (let a = -2.4; a < -1.5; a += 0.004) {
  for (let w = -1.2; w <= 1.2; w += 0.4) {
    const x = Math.round(o2x + (R - 10 + w) * Math.cos(a)), y = Math.round(cy + (R - 10 + w) * Math.sin(a));
    const i = (y * W + x) * 3;
    px[i] = clamp(px[i] + 70); px[i + 1] = clamp(px[i + 1] + 70); px[i + 2] = clamp(px[i + 2] + 66);
  }
}

// ---------------------------------------------------------------- PNG
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type, "ascii"), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(zlib.crc32(td) >>> 0);
  return Buffer.concat([len, td, crc]);
}
const raw = Buffer.alloc((W * 3 + 1) * H);
for (let y = 0; y < H; y++) { raw[y * (W * 3 + 1)] = 0; px.copy(raw, y * (W * 3 + 1) + 1, y * W * 3, (y + 1) * W * 3); }
const ihdr = Buffer.alloc(13);
ihdr.writeUInt32BE(W, 0); ihdr.writeUInt32BE(H, 4); ihdr[8] = 8; ihdr[9] = 2;
const png = Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", zlib.deflateSync(raw, { level: 9 })), chunk("IEND", Buffer.alloc(0))]);
fs.mkdirSync(path.join(root, "art"), { recursive: true });
const out = path.join(root, "art", "woogle-wordmark-400.png");
fs.writeFileSync(out, png);
console.log(`${path.relative(root, out)}: ${W}x${H}, ${(png.length / 1024).toFixed(0)} KB`);
