#!/usr/bin/env node
/**
 * 零依赖 PNG 图标生成器：为飞牛 fnOS .fpk 生成 64x64 与 256x256 规范图标。
 * 使用单一矢量/像素绘制函数，统一输出到 ICON.PNG、ICON_256.PNG 及 app/ui/images/。
 */
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');
const fpkDir = path.join(repoRoot, 'fnos-fpk');

// CRC32 表（PNG chunk 校验必需）
const crcTable = new Uint32Array(256);
for (let n = 0; n < 256; n++) {
  let c = n;
  for (let k = 0; k < 8; k++) {
    c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
  }
  crcTable[n] = c >>> 0;
}

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c = crcTable[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makeChunk(type, data) {
  const typeBuf = Buffer.from(type, 'ascii');
  const lenBuf = Buffer.alloc(4);
  lenBuf.writeUInt32BE(data.length, 0);
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([lenBuf, typeBuf, data, crcBuf]);
}

function encodePng(width, height, rgba) {
  const signature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // color type RGBA
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const stride = width * 4 + 1;
  const raw = Buffer.alloc(stride * height);
  for (let y = 0; y < height; y++) {
    raw[y * stride] = 0; // filter None
    rgba.copy(raw, y * stride + 1, y * width * 4, (y + 1) * width * 4);
  }

  const idat = zlib.deflateSync(raw, { level: 9 });
  return Buffer.concat([
    signature,
    makeChunk('IHDR', ihdr),
    makeChunk('IDAT', idat),
    makeChunk('IEND', Buffer.alloc(0)),
  ]);
}

function clamp(v, min, max) {
  return Math.max(min, Math.min(max, v));
}

function smoothstep(edge0, edge1, x) {
  const t = clamp((x - edge0) / (edge1 - edge0), 0, 1);
  return t * t * (3 - 2 * t);
}

// 渲染圆角深空渐变背景 + Antigravity 悬浮 "A" 字形与光环
function renderIcon(size) {
  const rgba = Buffer.alloc(size * size * 4);
  const aa = 1.5 / size;

  for (let py = 0; py < size; py++) {
    for (let px = 0; px < size; px++) {
      // 归一化坐标 [-1, 1]
      const u = ((px + 0.5) / size) * 2 - 1;
      const v = ((py + 0.5) / size) * 2 - 1;

      // 圆角矩形 SDF（半径 0.38）
      const r = 0.38;
      const bx = Math.abs(u) - (0.94 - r);
      const by = Math.abs(v) - (0.94 - r);
      const sdfBox = Math.hypot(Math.max(bx, 0), Math.max(by, 0)) + Math.min(Math.max(bx, by), 0) - r;
      const bgAlpha = 1 - smoothstep(-aa, aa, sdfBox);

      if (bgAlpha <= 0) continue;

      // 深蓝到靛紫渐变背景 + 柔和顶部光晕
      const gradT = clamp((u * 0.45 + v * 0.55 + 1) * 0.5, 0, 1);
      const glow = Math.exp(-((u + 0.25) ** 2 + (v + 0.35) ** 2) * 2.2);
      let cr = 18 + gradT * 26 + glow * 32;
      let cg = 24 + gradT * 38 + glow * 64;
      let cb = 54 + gradT * 96 + glow * 90;

      // 外圈细微轨道环
      const orbitDist = Math.abs(Math.hypot(u * 0.95, v * 1.18) - 0.68);
      const orbitMask = (1 - smoothstep(0.012, 0.032, orbitDist)) * 0.35;
      cr = cr * (1 - orbitMask) + 120 * orbitMask;
      cg = cg * (1 - orbitMask) + 210 * orbitMask;
      cb = cb * (1 - orbitMask) + 255 * orbitMask;

      // 悬浮 "A" 标志（左右斜臂 + 中间悬浮弧光）
      const ay = v + 0.04;
      const inY = ay > -0.52 && ay < 0.52;
      const expectedX = (ay + 0.52) * 0.46;
      const distArm = Math.abs(Math.abs(u) - expectedX);
      const armMask = inY ? (1 - smoothstep(0.075, 0.075 + aa * 2.2, distArm)) : 0;

      // 顶部圆润尖角融合
      const tipDist = Math.hypot(u, ay + 0.50);
      const tipMask = 1 - smoothstep(0.085, 0.085 + aa * 2.2, tipDist);

      // 中间悬浮弧形横杠
      const barY = ay - 0.14 + (u * u) * 0.35;
      const barMask = Math.abs(u) < 0.31
        ? (1 - smoothstep(0.055, 0.055 + aa * 2.2, Math.abs(barY)))
        : 0;

      const logoMask = clamp(Math.max(armMask, tipMask, barMask), 0, 1);

      if (logoMask > 0) {
        // 标志内部使用青蓝 -> 浅紫高光渐变
        const lt = clamp((v + 0.55) / 1.1, 0, 1);
        const lr = 110 + lt * 145;
        const lg = 235 - lt * 20;
        const lb = 255;
        cr = cr * (1 - logoMask) + lr * logoMask;
        cg = cg * (1 - logoMask) + lg * logoMask;
        cb = cb * (1 - logoMask) + lb * logoMask;
      }

      const idx = (py * size + px) * 4;
      rgba[idx] = clamp(Math.round(cr), 0, 255);
      rgba[idx + 1] = clamp(Math.round(cg), 0, 255);
      rgba[idx + 2] = clamp(Math.round(cb), 0, 255);
      rgba[idx + 3] = clamp(Math.round(bgAlpha * 255), 0, 255);
    }
  }

  return encodePng(size, size, rgba);
}

const outputs = [
  { size: 64, file: path.join(fpkDir, 'ICON.PNG') },
  { size: 256, file: path.join(fpkDir, 'ICON_256.PNG') },
  { size: 64, file: path.join(fpkDir, 'app', 'ui', 'images', 'icon_64.png') },
  { size: 256, file: path.join(fpkDir, 'app', 'ui', 'images', 'icon_256.png') },
];

const cache = new Map();
for (const { size, file } of outputs) {
  if (!cache.has(size)) {
    cache.set(size, renderIcon(size));
  }
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, cache.get(size));
  console.log(`[generate-icons] generated ${size}x${size} -> ${path.relative(repoRoot, file)}`);
}
