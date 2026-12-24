/* Original landscape backgrounds. Run with Node 24 from the repository root. */
const fs = require('node:fs')
const {crc32, deflateSync} = require('node:zlib')
const themes = {
  forest: ['c4e5dd','fff7dc','608d85',75],
  sea: ['b0dcf3','fff7e1','4b9ec1',16],
  sand: ['f9d7ac','fffaea','ba8055',52],
  dusk: ['d5c8f1','ffe3de','8968a5',35],
}
function word(x) {
  const b = Buffer.alloc(4)
  b.writeUInt32BE(x)
  return b
}
function chunk(name, data) {
  const body = Buffer.concat([Buffer.from(name), data])
  return Buffer.concat([word(data.length), body, word(crc32(body))])
}
const w = 1290, h = 570
const mix = (a,b,t) => a.map((v,i) => v+(b[i]-v)*t)
const rgb = hex => Array.from(Buffer.from(hex,'hex'))
for (const [name,[top,light,ink,amplitude]] of Object.entries(themes)) {
  const pixels = Buffer.alloc((3*w+1)*h)
  const sky = rgb(top), sun = rgb(light), ridge = rgb(ink)
  for (let y=0;y<h;y++) {
    const base = mix(sky,sun,Math.min(1,y/410))
    for (let x=0;x<w;x++) {
      const d = Math.hypot(x-968,y-191)
      let c = mix(base,[255,253,236],d < 65 ? .95 : .66*Math.exp(-d*d/40000))
      for(let i=0;i<4;i++){
        const edge = 345+i*55+amplitude*(.62*Math.cos(x/153+i*2)+.25*Math.sin(x/68+i)+.13*Math.cos(x/42-i))
        if (y>edge) c=mix(c,ridge,(.20+i*.06)*Math.min(1,y-edge))
      }
      pixels.set(c.map(Math.round),y*(3*w+1)+1+x*3)
    }
  }
  const header = Buffer.concat([word(w),word(h),Buffer.from([8,2,0,0,0])])
  fs.writeFileSync('Resources/Assets.xcassets/Scene-'+name+'.imageset/sky.png',
    Buffer.concat([Buffer.from('89504e470d0a1a0a','hex'),chunk('IHDR',header),
      chunk('IDAT',deflateSync(pixels)),chunk('IEND',Buffer.alloc(0))]))
}
