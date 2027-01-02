// Native offscreen UI captures for DITAutoImport site-feed.
// Run from project root: node site-feed/scripts/screenshots.cjs
const { execFileSync } = require('node:child_process')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { composeStage } = require('./stage.cjs')

const feed = path.resolve(__dirname, '..')
const root = path.dirname(feed)
const target = process.argv[2] ? path.resolve(process.argv[2]) : feed

let sharp
try {
  sharp = require('sharp')
} catch {
  sharp = require(path.resolve(root, '../../个人网站/node_modules/sharp'))
}

async function main() {
  const appBin = path.join(root, 'build/DITAutoImport.app/Contents/MacOS/DITAutoImport')
  if (!fs.existsSync(appBin)) {
    throw new Error(`Missing built binary at ${appBin}; run scripts/build-app.sh first.`)
  }
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'dit-site-feed-'))
  try {
    execFileSync(appBin, ['--verify-gui-assets', '--render-preview', tmp], {
      cwd: root,
      stdio: 'inherit',
    })

    fs.mkdirSync(target, { recursive: true })
    const winBg = '#F5F2ED'
    await composeStage(
      sharp,
      [
        { input: path.join(tmp, 'v15_tab1_disconnected.png'), background: winBg },
        { input: path.join(tmp, 'v15_tab1_multidevice.png'), background: winBg },
      ],
      path.join(target, 'hero-21x9.webp'),
      'banner',
    )

    const quads = [
      'v15_tab1_connected.png',
      'v16_tab1_dualcopy.png',
      'v15_tab3_lut_photo.png',
      'v16_tab2_scenarios.png',
    ]
    await Promise.all(
      quads.map((file, i) =>
        composeStage(
          sharp,
          [{ input: path.join(tmp, file), background: winBg }],
          path.join(target, `quad-${i + 1}.webp`),
          'screen',
        ),
      ),
    )

    for (const f of ['hero-21x9.webp', 'quad-1.webp', 'quad-2.webp', 'quad-3.webp', 'quad-4.webp']) {
      console.log(`✓ ${f} (${fs.statSync(path.join(target, f)).size} bytes)`)
    }
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true })
  }
}

main().catch((err) => {
  console.error(err)
  process.exitCode = 1
})
