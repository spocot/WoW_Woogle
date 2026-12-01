// Draws Woogle's icon: a magnifying glass with a bold "W" in the lens, off-white on a dark disc.
//   node icon.mjs  ->  ../media/woogle-icon.tga      64x64, 32-bit with alpha: what the client loads
//                      ../art/woogle-logo-400.png     400x400 CurseForge logo: the icon on a noir
//                                                     venetian-blind background
//                      ../art/woogle-icon-preview.png 64 px at 4x, and the ~20 px minimap size at 8x
// The shape is defined on a 64-unit grid and rendered at any size with supersampling.
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const U = 64; // design grid

function segDist(px, py, ax, ay, bx, by) {
  const dx = bx - ax, dy = by - ay;
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(px - ax - t * dx, py - ay - t * dy);
}

// geometry on the 64-unit grid (y down)
const C = 32, DISC = 31.5;                   // dark disc
const LX = 27.5, LY = 27, LR = 18.5, LT = 5;  // lens ring: center, centerline radius, thickness
const HA = Math.PI / 4;                       // handle direction (down-right)
const H0 = [LX + (LR + 1.5) * Math.cos(HA), LY + (LR + 1.5) * Math.sin(HA)];
const H1 = [LX + (LR + 13) * Math.cos(HA), LY + (LR + 13) * Math.sin(HA)];
const W = [[15.5, 19], [21, 35], [27.5, 24.5], [34, 35], [39.5, 19]]; // the W's stroke points
const WR = 2.6;                               // half stroke width
const GLINT_R = LR - 4.5, GLINT_A0 = -2.1, GLINT_A1 = -1.35, GLINT_W = 0.7;

// colour at a point of the design grid: [r, g, b, a], straight alpha
function sample(x, y) {
  const dc = Math.hypot(x - C, y - C);
  if (dc > DISC) return [0, 0, 0, 0];
  const lightT = Math.max(0, 1 - Math.hypot(x - 14, y - 10) / 60); // soft light from the top left
  let r = 0.09 + 0.07 * lightT, g = r, b = r * 0.97;
  if (dc > DISC - 1.6) { r = g = b = 0.42; }                          // thin rim
  const dl = Math.hypot(x - LX, y - LY);
  if (dl < LR - LT / 2) { r += 0.05; g += 0.05; b += 0.05; }          // lens glass
  const ang = Math.atan2(y - LY, x - LX);
  if (Math.abs(dl - GLINT_R) < GLINT_W && ang > GLINT_A0 && ang < GLINT_A1) { r += 0.35; g += 0.35; b += 0.35; }
  const ink = [0.93, 0.91, 0.86];
  if (Math.abs(dl - LR) <= LT / 2) [r, g, b] = ink;
  for (let i = 0; i < W.length - 1; i++) {
    if (segDist(x, y, W[i][0], W[i][1], W[i + 1][0], W[i + 1][1]) <= WR) { [r, g, b] = ink; break; }
  }
  if (segDist(x, y, H0[0], H0[1], H1[0], H1[1]) <= 4) [r, g, b] = [0.78, 0.76, 0.72];
  return [Math.min(1, r), Math.min(1, g), Math.min(1, b), 1];
}

// the icon at `size` pixels: Float32Array RGBA (straight alpha)
function renderIcon(size, ss) {
  const k = U / size, out = new Float32Array(size * size * 4);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let r = 0, g = 0, b = 0, a = 0;
      for (let sy = 0; sy < ss; sy++) for (let sx = 0; sx < ss; sx++) {
        const [sr, sg, sb, sa] = sample((x + (sx + 0.5) / ss) * k, (y + (sy + 0.5) / ss) * k);
        r += sr * sa; g += sg * sa; b += sb * sa; a += sa;
      }
      const i = (y * size + x) * 4;
      out[i] = a ? r / a : 0; out[i + 1] = a ? g / a : 0; out[i + 2] = a ? b / a : 0; out[i + 3] = a / (ss * ss);
    }
  }
  return out;
}

const to8 = (v) => Math.max(0, Math.min(255, Math.round(v * 255)));
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type, "ascii"), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(zlib.crc32(td) >>> 0);
  return Buffer.concat([len, td, crc]);
}
function writePng(file, w, h, rgb) {
  const raw = Buffer.alloc((w * 3 + 1) * h);
  for (let y = 0; y < h; y++) rgb.copy(raw, y * (w * 3 + 1) + 1, y * w * 3, (y + 1) * w * 3);
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 2;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr),
    chunk("IDAT", zlib.deflateSync(raw, { level: 9 })), chunk("IEND", Buffer.alloc(0))]));
}

// ---------------------------------------------------------------- 64 px in-game icon (TGA)
const S = 64;
const icon = renderIcon(S, 6);
const tga = Buffer.alloc(18 + S * S * 4);
tga[2] = 2;                                   // uncompressed true colour
tga.writeUInt16LE(S, 12); tga.writeUInt16LE(S, 14);
tga[16] = 32; tga[17] = 0x28;                 // 32 bpp, top-left origin, 8 alpha bits
for (let p = 0; p < S * S; p++) {
  const o = 18 + p * 4, i = p * 4;
  tga[o] = to8(icon[i + 2]); tga[o + 1] = to8(icon[i + 1]); tga[o + 2] = to8(icon[i]); tga[o + 3] = to8(icon[i + 3]);
}
fs.mkdirSync(path.join(root, "media"), { recursive: true });
fs.writeFileSync(path.join(root, "media", "woogle-icon.tga"), tga);

// ---------------------------------------------------------------- 400 px CurseForge logo (PNG)
{
  const L = 400, M = 20, IS = L - 2 * M; // icon size inside a 20 px margin
  const big = renderIcon(IS, 3);
  const smooth = (a, b, v) => { const t = Math.max(0, Math.min(1, (v - a) / (b - a))); return t * t * (3 - 2 * t); };
  const rgb = Buffer.alloc(L * L * 3);
  let seed = 7;
  const rand = () => ((seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff);
  for (let y = 0; y < L; y++) {
    for (let x = 0; x < L; x++) {
      // noir room: light through blinds from the top left, vignette, grain
      const u = y - x * 0.36, m = ((u % 30) + 30) % 30;
      const stripe = smooth(0, 3, m) * (1 - smooth(15, 18, m));
      const beam = 1 - smooth(90, 460, x * 0.55 + y * 0.83);
      const vig = 1 - 0.6 * (((x - L / 2) ** 2 + (y - L / 2) ** 2) / ((L / 2) ** 2 * 2));
      let v = ((15 + 40 * stripe * beam) * vig + (rand() - 0.5) * 8) / 255;
      let r = v * 1.03, g = v, b = v * 0.94;
      // soft shadow of the disc, offset down-right
      const ds = Math.hypot(x - (L / 2 + 8), y - (L / 2 + 10));
      const sh = 1 - smooth(IS / 2 - 6, IS / 2 + 14, ds);
      r *= 1 - 0.6 * sh; g *= 1 - 0.6 * sh; b *= 1 - 0.6 * sh;
      // the icon on top
      const ix = x - M, iy = y - M;
      if (ix >= 0 && iy >= 0 && ix < IS && iy < IS) {
        const i = (iy * IS + ix) * 4, a = big[i + 3];
        r = big[i] * a + r * (1 - a); g = big[i + 1] * a + g * (1 - a); b = big[i + 2] * a + b * (1 - a);
      }
      const o = (y * L + x) * 3;
      rgb[o] = to8(r); rgb[o + 1] = to8(g); rgb[o + 2] = to8(b);
    }
  }
  writePng(path.join(root, "art", "woogle-logo-400.png"), L, L, rgb);
}

// ---------------------------------------------------------------- preview of the in-game sizes
{
  const small = renderIcon(20, 8);
  const PW = 256 + 16 + 160 + 16, PH = 256 + 16;
  const prev = Buffer.alloc(PW * PH * 3, 0x55);
  const blit = (src, n, scale, ox, oy) => {
    for (let y = 0; y < n * scale; y++) for (let x = 0; x < n * scale; x++) {
      const i = (Math.floor(y / scale) * n + Math.floor(x / scale)) * 4, a = src[i + 3];
      const o = ((oy + y) * PW + ox + x) * 3;
      for (const k of [0, 1, 2]) prev[o + k] = to8(src[i + k] * a + (0x55 / 255) * (1 - a));
    }
  };
  blit(icon, S, 4, 8, 8);
  blit(small, 20, 8, 256 + 24, 8);
  writePng(path.join(root, "art", "woogle-icon-preview.png"), PW, PH, prev);
}
console.log("media/woogle-icon.tga, art/woogle-logo-400.png and art/woogle-icon-preview.png written");
