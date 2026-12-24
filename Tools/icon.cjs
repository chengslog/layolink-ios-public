// Bundle the supplied LayoLink artwork. The mark and wordmark are original vector assets.
// Only the local asset compiler needs sharp, Playwright and Chrome. CI validates the export.
'use strict'
const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
const assert = require('node:assert/strict')

const root = path.resolve(__dirname, '..')
const catalog = path.join(root, 'Resources/Assets.xcassets')
const input = path.join(root, 'Brand/LayoLink-Mark.svg')
const material = path.join(root, 'Brand/SoftGlass.css')
const homeMark = path.join(catalog, 'LayoLinkMark.imageset/LayoLinkMark.svg')
const signature = path.join(catalog, 'LayoLinkSignature.imageset/LayoLinkSignature.svg')
const folder = path.join(catalog, 'AppIcon.appiconset')
const image = path.join(folder, 'LayoLink.png')
const digest = data => createHash('sha256').update(data).digest('hex')
const info = { author: 'xcode', version: 1 }
const icons = {
  images: [{ filename: 'LayoLink.png', idiom: 'universal', platform: 'ios', size: '1024x1024' }],
  info,
}
const signatures = {
  images: [{ filename: 'LayoLinkSignature.svg', idiom: 'universal' }],
  info,
  properties: { 'preserves-vector-representation': true, 'template-rendering-intent': 'original' },
}
function checkSources() {
  assert.equal(digest(fs.readFileSync(input)),
    '841fc51e769e698c9bad8d60eca1b75385c84eae6a211d8f5a3f366ffbf6c1aa', 'Unexpected LayoLink mark')
  assert.equal(digest(fs.readFileSync(signature)),
    'e9c0af48fac778cfafa68530df771d8d24209c643eb6ac9c6278b34b3a73f327', 'Unexpected LayoLink lockup')
}

function checkExport(png) {
  assert.equal(png.subarray(0, 8).toString('hex'), '89504e470d0a1a0a')
  assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20), png[24], png[25]], [1024, 1024, 8, 2])
  assert.equal(digest(png), '100f511188d784b6d0be494b578308aeef4ba898499b99ae7fad1509cfe182b3',
    'Unexpected LayoLink app icon. Check the renderer version before replacing the approved PNG.')
}

function checkCatalog() {
  assert.deepEqual(fs.readFileSync(homeMark), fs.readFileSync(input), 'Home header must use the original standalone SVG')
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(path.dirname(homeMark), 'Contents.json'))), {
    ...signatures, images: [{ filename: 'LayoLinkMark.svg', idiom: 'universal' }],
  })
  const png = fs.readFileSync(image)
  checkExport(png)
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(folder, 'Contents.json'))), icons)
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(path.dirname(signature), 'Contents.json'))), signatures)
  console.log('PASS   叠应 LayoLink · original home mark, lockup and opaque 1024px soft glass app icon')
}

async function renderSurface(mark) {
  // The two inner reflections follow the preview's contour. The OS supplies the
  // final outline and drop shadow, so the exported canvas has no corner cutouts.
  const projection = v => (50 + 50 * Math.sign(v) * Math.abs(v) ** (2 / 4.68)).toFixed(3) + '%'
  const points = Array.from({ length: 240 }, (_, i) => {
    const theta = i * Math.PI * 2 / 240
    return projection(Math.cos(theta)) + ' ' + projection(Math.sin(theta))
  })
  const css = fs.readFileSync(material, 'utf8')
  const { chromium } = require('playwright')
  const browser = await chromium.launch({ channel: 'chrome', headless: true })
  try {
    const page = await browser.newPage({ viewport: { width: 1024, height: 1024 }, deviceScaleFactor: 1 })
    await page.context().setOffline(true)
    await page.route('**/*', route => route.request().url() === 'https://icon.invalid/mark.png'
      ? route.fulfill({ contentType: 'image/png', body: mark }) : route.abort())
    await page.setContent('<!doctype html><style>:root{--app-shape:polygon(' + points.join(',') +
      ')}' + css + '</style><body class="soft"><div class="face"><img src="https://icon.invalid/mark.png" alt=""></div></body>')
    await page.locator('img').evaluate(el => el.decode())
    console.log('Icon renderer:', browser.version())
    return await page.screenshot({ type: 'png', omitBackground: false })
  } finally {
    await browser.close()
  }
}

async function build() {
  checkSources()
  assert.equal(digest(fs.readFileSync(material, 'utf8').replaceAll('\r\n', '\n')),
    '1c043a206c138be2b690bb2e4822bef4cc42ad99d72fa516c7d6769bf493a0a9', 'Unexpected icon material')
  if (process.argv.includes('--check')) return checkCatalog()
  const sharp = require('sharp')
  // Fit the entire supplied SVG inside the clear space. Preserve aspect and all outer details.
  const mark = await sharp(input, { density: 288 })
    .resize(820, 820, { fit: 'contain', background: 'white' })
    .extend({ top: 102, right: 102, bottom: 102, left: 102, background: 'white' })
    .flatten({ background: 'white' }).toColourspace('srgb').removeAlpha()
    .png({ compressionLevel: 9, palette: false }).toBuffer()
  assert.equal(digest(mark), '856dae0207ae2e2213d6d0e18b70322f29ebf8643668eeeaf0cacb930ea5c618',
    'The original logo layout must remain identical to build 26')
  const png = await renderSurface(mark)
  checkExport(png)
  fs.writeFileSync(image, png)
  console.log('Compiled LayoLink app icon', digest(png))
}
build().catch(e => { console.error(e); process.exitCode = 1 })
