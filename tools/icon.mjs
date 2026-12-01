// Draws Woogle's in-game icon: a magnifying glass with a bold "W" in the lens, off-white on a
// dark disc (the CurseForge logo's style, condensed so it reads at minimap size).
//   node icon.mjs  ->  ../media/woogle-icon.tga (64x64, 32-bit with alpha, what the client loads)
//                      ../art/woogle-icon-preview.png (64 px at 4x, and the ~20 px minimap size at 8x)
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const S = 64, SS = 6; // size, supersampling per axis

function segDist(px, py, ax, ay, bx, by) {
  const dx = bx - ax, dy = by - ay;
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(px - ax - t * dx, py - ay - t * dy);
}

// geometry (pixels, y down)
const C = 32, DISC = 31.5;                   // dark disc
const LX = 27.5, LY = 27, LR = 18.5, LT = 5;  // lens ring: center, centerline radius, thickness
const HA = Math.PI / 4;                       // handle direction (down-right)
const H0 = [LX + (LR + 1.5) * Math.cos(HA), LY + (LR + 1.5) * Math.sin(HA)];
const H1 = [LX + (LR + 13) * Math.cos(HA), LY + (LR + 13) * Math.sin(HA)];
// "W": four strokes inside the lens
const W = [[15.5, 19], [21, 35], [27.5, 24.5], [34, 35], [39.5, 19]];
const WR = 2.6;                               // half stroke width

function sample(x, y) {
  // returns [r, g, b, a] in 0..1 (premultiplied-free, straight alpha)
  const dc = Math.hypot(x - C, y - C);
  if (dc > DISC) return [0, 0, 0, 0];
  // disc: dark with a soft light from the top left and a thin rim
  const lightT = Math.max(0, 1 - Math.hypot(x - 14, y - 10) / 60);
  let r = 0.09 + 0.07 * lightT, g = r, b = r * 0.97;
  if (dc > DISC - 1.6) { r = g = b = 0.42; }
  // lens glass: slightly lighter inside the ring
  const dl = Math.hypot(x - LX, y - LY);
  if (dl < LR - LT / 2) { r += 0.05; g += 0.05; b += 0.05; }
  const ink = [0.93, 0.91, 0.86];
  const inRing = Math.abs(dl - LR) <= LT / 2;
  const inHandle = segDist(x, y, H0[0], H0[1], H1[0], H1[1]) <= 4;
  let inW = false;
  for (let i = 0; i < W.length - 1; i++) {
    if (segDist(x, y, W[i][0], W[i][1], W[i + 1][0], W[i + 1][1]) <= WR) { inW = true; break; }
  }
  if (inRing || inW) [r, g, b] = ink;
  if (inHandle) [r, g, b] = [0.78, 0.76, 0.72];
  return [r, g, b, 1];
}

// render with supersampling
const rgba = new Float32Array(S * S * 4);
for (let y = 0; y < S; y++) {
  for (let x = 0; x < S; x++) {
    let r = 0, g = 0, b = 0, a = 0;
    for (let sy = 0; sy < SS; sy++) for (let sx = 0; sx < SS; sx++) {
      const [sr, sg, sb, sa] = sample(x + (sx + 0.5) / SS, y + (sy + 0.5) / SS);
      r += sr * sa; g += sg * sa; b += sb * sa; a += sa;
    }
    const i = (y * S + x) * 4, n = SS * SS;
    rgba[i] = a ? r / a : 0; rgba[i + 1] = a ? g / a : 0; rgba[i + 2] = a ? b / a : 0; rgba[i + 3] = a / n;
  }
}
// lens glint: a short arc at the top of the lens, between the arms of the W
for (let t = -2.1; t < -1.35; t += 0.01) {
  const x = Math.round(LX + (LR - 4.5) * Math.cos(t)), y = Math.round(LY + (LR - 4.5) * Math.sin(t));
  const i = (y * S + x) * 4;
  for (const k of [0, 1, 2]) rgba[i + k] = Math.min(1, rgba[i + k] + 0.35);
}
const to8 = (v) => Math.max(0, Math.min(255, Math.round(v * 255)));

// TGA: uncompressed true colour, 32 bpp, top-left origin, 8 alpha bits
const tga = Buffer.alloc(18 + S * S * 4);
tga[2] = 2;
tga.writeUInt16LE(S, 12); tga.writeUInt16LE(S, 14);
tga[16] = 32; tga[17] = 0x28;
for (let p = 0; p < S * S; p++) {
  const o = 18 + p * 4, i = p * 4;
  tga[o] = to8(rgba[i + 2]); tga[o + 1] = to8(rgba[i + 1]); tga[o + 2] = to8(rgba[i]); tga[o + 3] = to8(rgba[i + 3]);
}
fs.mkdirSync(path.join(root, "media"), { recursive: true });
fs.writeFileSync(path.join(root, "media", "woogle-icon.tga"), tga);

// preview: the icon at 4x and a box-filtered 20 px version at 8x, on a mid-grey background
function down(n) {
  const out = new Float32Array(n * n * 4), f = S / n;
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) {
    let r = 0, g = 0, b = 0, a = 0, c = 0;
    for (let yy = Math.floor(y * f); yy < Math.floor((y + 1) * f); yy++) for (let xx = Math.floor(x * f); xx < Math.floor((x + 1) * f); xx++) {
      const i = (yy * S + xx) * 4; r += rgba[i] * rgba[i + 3]; g += rgba[i + 1] * rgba[i + 3]; b += rgba[i + 2] * rgba[i + 3]; a += rgba[i + 3]; c++;
    }
    const o = (y * n + x) * 4; out[o] = a ? r / a : 0; out[o + 1] = a ? g / a : 0; out[o + 2] = a ? b / a : 0; out[o + 3] = a / c;
  }
  return out;
}
const small = down(20);
const PW = 256 + 16 + 160 + 16, PH = 256 + 16;
const prev = Buffer.alloc(PW * PH * 3, 0x55);
function blit(src, n, scale, ox, oy) {
  for (let y = 0; y < n * scale; y++) for (let x = 0; x < n * scale; x++) {
    const i = (Math.floor(y / scale) * n + Math.floor(x / scale)) * 4, a = src[i + 3];
    const o = ((oy + y) * PW + ox + x) * 3;
    for (const k of [0, 1, 2]) prev[o + k] = to8(src[i + k] * a + (0x55 / 255) * (1 - a));
  }
}
blit(rgba, S, 4, 8, 8);
blit(small, 20, 8, 256 + 24, 8);
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type, "ascii"), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(zlib.crc32(td) >>> 0);
  return Buffer.concat([len, td, crc]);
}
const raw = Buffer.alloc((PW * 3 + 1) * PH);
for (let y = 0; y < PH; y++) prev.copy(raw, y * (PW * 3 + 1) + 1, y * PW * 3, (y + 1) * PW * 3);
const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(PW, 0); ihdr.writeUInt32BE(PH, 4); ihdr[8] = 8; ihdr[9] = 2;
fs.mkdirSync(path.join(root, "art"), { recursive: true });
fs.writeFileSync(path.join(root, "art", "woogle-icon-preview.png"),
  Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", zlib.deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]));
console.log("media/woogle-icon.tga (64x64 RGBA) and art/woogle-icon-preview.png written");
