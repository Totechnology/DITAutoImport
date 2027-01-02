// Canonical stage template for ALL software & system demo images on gongchenyu.online.
// Keep byte-identical copies in:
//   个人网站/scripts/stage.cjs
//   DIT/DITAutoImport/site-feed/scripts/stage.cjs
//   NovaLink/site-feed/scripts/stage.cjs
//   小抽屉/site-feed/scripts/stage.cjs
const STAGE_BG = '#EEF2F7'
const STAGE_RGB = [238, 241, 247]

const SPEC = {
  banner: {
    width: 1680,
    height: 720,
    radius: 20,
    windows: [
      { x: 56, y: 120, w: 768, h: 480 },
      { x: 856, y: 120, w: 768, h: 480 },
    ],
  },
  screen: {
    width: 1600,
    height: 1000,
    radius: 24,
    windows: [{ x: 64, y: 40, w: 1472, h: 920 }],
  },
}

async function composeWindow(sharp, item, box, radius) {
  const background = item.background || '#FFFFFF'
  const fit = item.fit || 'cover'
  const position = item.position || 'centre'
  const resized = await sharp(item.input)
    .resize(box.w, box.h, { fit, position, kernel: sharp.kernel.lanczos3, background })
    .png()
    .toBuffer()
  const base = await sharp({
    create: { width: box.w, height: box.h, channels: 3, background },
  })
    .composite([{ input: resized, left: 0, top: 0 }])
    .png()
    .toBuffer()

  const mask = Buffer.from(
    `<svg width="${box.w}" height="${box.h}" xmlns="http://www.w3.org/2000/svg"><rect width="${box.w}" height="${box.h}" rx="${radius}" fill="#fff"/></svg>`,
  )
  const border = Buffer.from(
    `<svg width="${box.w}" height="${box.h}" xmlns="http://www.w3.org/2000/svg"><rect x="0.75" y="0.75" width="${box.w - 1.5}" height="${box.h - 1.5}" rx="${radius - 0.75}" fill="none" stroke="rgba(15,23,42,0.10)" stroke-width="1.5"/></svg>`,
  )
  return sharp(base)
    .composite([{ input: mask, blend: 'dest-in' }, { input: border }])
    .png()
    .toBuffer()
}

async function composeStage(sharp, items, outPath, kind) {
  const spec = SPEC[kind]
  if (!spec) throw new Error(`Unknown stage kind: ${kind}`)
  if (items.length !== spec.windows.length) {
    throw new Error(`${kind} expects ${spec.windows.length} window(s), got ${items.length}`)
  }

  const shadows = spec.windows
    .map(
      (b) =>
        `<rect x="${b.x}" y="${b.y + 8}" width="${b.w}" height="${b.h}" rx="${spec.radius}" fill="rgba(15,23,42,0.14)" filter="url(#sh)"/>`,
    )
    .join('')
  const svg = Buffer.from(
    `<svg width="${spec.width}" height="${spec.height}" xmlns="http://www.w3.org/2000/svg">` +
      `<defs><filter id="sh" x="-10%" y="-10%" width="120%" height="130%"><feGaussianBlur stdDeviation="12"/></filter></defs>` +
      `<rect width="${spec.width}" height="${spec.height}" fill="${STAGE_BG}"/>` +
      shadows +
      `</svg>`,
  )

  const composites = []
  for (let i = 0; i < items.length; i++) {
    const box = spec.windows[i]
    const buf = await composeWindow(sharp, items[i], box, spec.radius)
    composites.push({ input: buf, left: box.x, top: box.y })
  }

  await sharp(svg)
    .composite(composites)
    .webp({ quality: 94, effort: 6 })
    .toFile(outPath)
}

module.exports = { STAGE_BG, STAGE_RGB, SPEC, composeStage }
