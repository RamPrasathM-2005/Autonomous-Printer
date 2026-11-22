'use strict';

function suggest({ data, width, height }) {
  const gray = new Uint8Array(width * height);
  let total = 0;
  for (let i = 0; i < gray.length; i++) {
    const j = i * 4;
    gray[i] = (77 * data[j] + 150 * data[j + 1] + 29 * data[j + 2]) >> 8;
    total += gray[i];
  }

  // A light page against a darker surface is the only case we infer.
  const cutoff = Math.max(130, total / gray.length + 18);
  const visited = new Uint8Array(gray.length);
  const queue = new Int32Array(gray.length);
  let best = null;
  let bestSize = 0;
  for (let seed = 0; seed < gray.length; seed++) {
    if (visited[seed] || gray[seed] < cutoff) continue;
    let size = 1;
    let border = 0;
    const extremes = [Infinity, -Infinity, -Infinity, Infinity];
    const points = [];
    visited[seed] = 1;
    queue[0] = seed;
    for (let i = 0; i < size; i++) {
      const pixel = queue[i];
      const x = pixel % width;
      const y = Math.floor(pixel / width);
      const scores = [x + y, x - y, x + y, x - y];
      for (let corner = 0; corner < 4; corner++) {
        const score = scores[corner];
        const minimum = corner === 0 || corner === 3;
        if (minimum ? score < extremes[corner] : score > extremes[corner]) {
          extremes[corner] = score;
          points[corner] = [x / (width - 1), y / (height - 1)];
        }
      }
      if (x <= 1 || y <= 1 || x >= width - 2 || y >= height - 2) border++;
      for (const neighbor of [
        x > 0 ? pixel - 1 : -1, x < width - 1 ? pixel + 1 : -1,
        pixel - width, pixel + width,
      ]) {
        if (neighbor < 0 || neighbor >= gray.length || visited[neighbor] ||
            gray[neighbor] < cutoff) continue;
        visited[neighbor] = 1;
        queue[size++] = neighbor;
      }
    }
    if (size > bestSize && size > gray.length * .15 && border < 4) {
      bestSize = size;
      best = points;
    }
  }
  return best;
}

function rectify({ data, width, height }, normalized) {
  const [a, b, c, d] = normalized.map(([x, y]) => [x * (width - 1), y * (height - 1)]);
  const distance = (p, q) => Math.hypot(p[0] - q[0], p[1] - q[1]);
  const w = Math.round(Math.max(distance(a, b), distance(d, c)));
  const h = Math.round(Math.max(distance(a, d), distance(b, c)));
  const scale = Math.min(1, 2600 / Math.max(w, h));
  const outW = Math.max(2, Math.round(w * scale));
  const outH = Math.max(2, Math.round(h * scale));
  // Map the unit square back to the source quadrilateral.
  const dx1 = b[0] - c[0], dx2 = d[0] - c[0];
  const dy1 = b[1] - c[1], dy2 = d[1] - c[1];
  const dx3 = a[0] - b[0] + c[0] - d[0];
  const dy3 = a[1] - b[1] + c[1] - d[1];
  const determinant = dx1 * dy2 - dx2 * dy1;
  if (Math.abs(determinant) < 1) throw new Error('Invalid corners');
  const g = (dx3 * dy2 - dx2 * dy3) / determinant;
  const k = (dx1 * dy3 - dx3 * dy1) / determinant;
  const ax = b[0] - a[0] + g * b[0], bx = d[0] - a[0] + k * d[0];
  const ay = b[1] - a[1] + g * b[1], by = d[1] - a[1] + k * d[1];
  const result = new Uint8ClampedArray(outW * outH * 4);
  for (let y = 0; y < outH; y++) {
    const v = y / (outH - 1);
    for (let x = 0; x < outW; x++) {
      const u = x / (outW - 1);
      const denominator = 1 + g * u + k * v;
      const sx = Math.max(0, Math.min(width - 1, (ax * u + bx * v + a[0]) / denominator));
      const sy = Math.max(0, Math.min(height - 1, (ay * u + by * v + a[1]) / denominator));
      const left = Math.floor(sx), top = Math.floor(sy);
      const right = Math.min(left + 1, width - 1), bottom = Math.min(top + 1, height - 1);
      const fx = sx - left, fy = sy - top;
      const offset = (y * outW + x) * 4;
      for (let channel = 0; channel < 3; channel++) {
        const upper = data[(top * width + left) * 4 + channel] * (1 - fx) +
          data[(top * width + right) * 4 + channel] * fx;
        const lower = data[(bottom * width + left) * 4 + channel] * (1 - fx) +
          data[(bottom * width + right) * 4 + channel] * fx;
        result[offset + channel] = upper * (1 - fy) + lower * fy;
      }
      result[offset + 3] = 255;
    }
  }
  return { data: result, width: outW, height: outH };
}

self.onmessage = ({ data: { image, corners } }) => {
  try {
    if (!corners) {
      self.postMessage({ corners: suggest(image) });
      return;
    }
    const result = rectify(image, corners);
    self.postMessage(result, [result.data.buffer]);
  } catch {
    self.postMessage({ error: true });
  }
};
