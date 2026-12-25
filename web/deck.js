// ui.web ABI v2. Keep the instance and its scratch planes alive across frames.
const canvas = document.querySelector('canvas')
const ctx = canvas.getContext('2d')
const form = document.querySelector('form')
const status = document.querySelector('[role=status]')
const token = document.querySelector('input')
const connectButton = document.querySelector('button')
const encoder = new TextEncoder()
const decoder = new TextDecoder()
const now = () => BigInt(Math.floor(performance.now()))
const buffers = new Map()
let wasm, socket, width, height, scale, wake, flags = 0

function reserve(name, bytes) {
  let buf = buffers.get(name)
  if (!buf || buf.size < bytes) {
    const size = Math.max(256, 2 ** Math.ceil(Math.log2(bytes)))
    const ptr = wasm.blood_alloc(size, 16) >>> 0
    if (!ptr) throw Error('Insufficient frame memory')
    if (buf) wasm.blood_free(buf.ptr, buf.size)
    buf = { ptr, size }
    buffers.set(name, buf)
  }
  return buf.ptr
}

function upload(text, send) {
  const data = encoder.encode(text)
  const p = reserve('input', data.length)
  new Uint8Array(wasm.memory.buffer, p, data.length).set(data)
  return send(p, data.length)
}

function flushCommands() {
  for (;;) {
    const size = wasm.leech_wasm_take_command_json(0, 0)
    if (!size) return
    const p = reserve('command', size)
    wasm.leech_wasm_take_command_json(p, size)
    if (socket?.readyState === WebSocket.OPEN) {
      socket.send(decoder.decode(new Uint8Array(wasm.memory.buffer, p, size)))
    }
  }
}

// Header word, byte stride, copy export suffix.
const planes = [
  [2, 80, 'copy_quads'], [3, 64, 'copy_tris'], [7, 64, 'copy_strokes'],
  [5, 64, 'copy_runs'], [4, 48, 'copy_icons'], [9, 32, 'copy_clips'], [10, 1, 'text_bytes']
]

function readFrame() {
  const p = reserve('header', 128)
  wasm.leech_wasm_frame_header(p, 32)
  const h = new Uint32Array(wasm.memory.buffer, p, 32).slice()
  if (h[0] !== 2) throw Error('Incompatible ui.web frame')
  const starts = {}
  for (const [word, stride, name] of planes) {
    const count = h[word]
    starts[word] = reserve(name, count * stride)
    if (count && wasm['leech_wasm_' + name](starts[word], count) !== count) {
      throw Error('Incomplete frame plane')
    }
  }
  // Never keep a JS view across an allocation or call that can grow memory.
  return { h, starts, view: new DataView(wasm.memory.buffer) }
}

function half(bits) {
  const exp = (bits >> 10) & 31
  const m = bits & 1023
  return (bits & 32768 ? -1 : 1) * (exp ? (1 + m / 1024) * 2 ** (exp - 15) : m / 16777216)
}

function srgb(v) {
  return Math.round(255 * (v <= 0.0031308 ? 12.92 * v : 1.055 * v ** (1 / 2.4) - 0.055))
}

function paint({ h, starts, view }) {
  const u = p => view.getUint32(p, true)
  const f = p => view.getFloat32(p, true)
  const b = p => view.getUint8(p)
  const halfAt = p => half(view.getUint16(p, true))
  const four = p => [f(p), f(p+4), f(p+8), f(p+12)]
  // GPU inks are premultiplied linear colors. Canvas expects straight sRGB.
  function ink(p) {
    const a = halfAt(p+6)
    if (!(a > 0)) return 'transparent'
    const c = off => srgb(halfAt(p+off) / a)
    return `rgba(${c(0)},${c(2)},${c(4)},${a})`
  }
  function clipAt(p, radii = 0) {
    const [x,y,w,height] = four(p)
    if (!w && !height) return
    ctx.beginPath()
    ctx.roundRect(x,y,w,height,radii)
    ctx.clip()
  }
  function clipSlot(index) {
    if (index >= h[9]) return
    const p = starts[9] + 32 * index
    clipAt(p, four(p+16))
  }
  function quad(p) {
    const [x,y,w,height] = four(p)
    const flags = u(p+36)
    if (flags & 64) clipSlot(flags >>> 16)
    else clipAt(p+16)
    ctx.beginPath()
    ctx.roundRect(x,y,w,height,[0,2,4,6].map(i => halfAt(p+40+i)))
    const gradient = u(p+32) === 5
    if (gradient) {
      const vertical = halfAt(p+72) > 0.5
      const g = ctx.createLinearGradient(x,y,vertical ? x : x+w,vertical ? y+height : y)
      g.addColorStop(0,ink(p+56))
      g.addColorStop(1,ink(p+64))
      ctx.fillStyle = g
    } else {
      ctx.fillStyle = ink(p+56)
      if (halfAt(p+72) > 0 && halfAt(p+78) > 0) {
        ctx.shadowColor = `rgba(0,0,0,${halfAt(p+78)})`
        ctx.shadowBlur = halfAt(p+72) * scale
        ctx.shadowOffsetY = halfAt(p+74) * scale
      }
    }
    ctx.fill()
    const border = halfAt(p+48)
    if (border > 0 && !gradient) {
      ctx.clip()
      ctx.strokeStyle = ink(p+64)
      ctx.lineWidth = 2 * border
      ctx.stroke()
    }
  }
  function triangle(p) {
    clipSlot(u(p+48))
    ctx.beginPath()
    ctx.moveTo(f(p), f(p+4))
    ctx.lineTo(f(p+8), f(p+12))
    ctx.lineTo(f(p+16), f(p+20))
    ctx.closePath()
    ctx.fillStyle = ink(p+24)
    ctx.fill()
  }
  function stroke(p) {
    clipSlot(u(p+48))
    const [x,y,cx,cy] = four(p)
    const [ex,ey,r,length] = four(p+16)
    const from = halfAt(p+32), to = halfAt(p+34)
    const caps = u(p+56)
    if (r <= 0 || to <= from) return
    ctx.lineWidth = 2*r
    ctx.lineCap = caps & 1 ? 'round' : 'butt'
    ctx.strokeStyle = ink(p+40)
    const period = halfAt(p+38)
    if ((caps & 16) && period > 0) {
      const on = period * u(p+52) / 255
      ctx.setLineDash([on, period-on])
    } else if (from > 0 || to < 1) {
      ctx.setLineDash([0, from*length, (to-from)*length, length])
    }
    ctx.beginPath()
    if (u(p+60) === 2) ctx.arc(x,y,ex,cx,cy,cy < cx)
    else {
      ctx.moveTo(x,y)
      ctx.quadraticCurveTo(cx,cy,ex,ey)
    }
    ctx.stroke()
  }
  function label(p, icon = false) {
    const [x,y,w,height] = four(p)
    const attr = b(p+43), align = icon ? 1 : attr & 3
    if (attr & 64) clipSlot(u(p+16))
    else clipAt(p+16)
    const offset = u(p+32), length = u(p+36)
    if (offset + length > h[10] || w <= 0) return
    const text = decoder.decode(new Uint8Array(view.buffer, starts[10]+offset,length))
    const face = icon ? 0 : b(p+42)
    const size = view.getUint16(p+40, true) / 16
    const weight = [400,500,600,700,400,300][face] || 400
    const family = face === 4 || face === 6 ? 'ui-monospace,monospace' : 'system-ui,sans-serif'
    ctx.font = `${weight} ${size}px ${family}`
    ctx.textAlign = ['left','center','right'][align]
    ctx.fillStyle = `rgba(${b(p+44)},${b(p+45)},${b(p+46)},${b(p+47)/255})`
    ctx.fillText(text, x + align*w/2 + (icon ? 0 : f(p+48)), y + height/2 + (icon ? 0 : f(p+52)), w)
  }

  ctx.setTransform(scale,0,0,scale,0,0)
  ctx.clearRect(0,0,width,height)
  ctx.textBaseline = 'middle'
  // Preserve paint order within each native band, then draw modal overlays.
  const bands = new Map()
  for (const [word,stride] of planes.slice(0,5)) {
    for (let i=0; i<h[word]; i++) {
      const p = starts[word]+i*stride
      let band
      if (word === 5 || word === 4) {
        const a = b(p+43)
        band = (a & 128 ? 256 : 0) + ((a & 72) === 72 ? u(p+20) & 255 : 0)
      } else {
        const attr = u(p + (word === 2 ? 36 : word === 3 ? 52 : 56))
        band = (attr & 4 ? 256 : 0) + ((attr >>> 8) & 255)
      }
      if (!bands.has(band)) bands.set(band, [])
      bands.get(band).push(word,p)
    }
  }
  for (const index of [...bands.keys()].sort((a,b) => a-b)) {
    const list = bands.get(index)
    for (let i=0; i<list.length; i+=2) {
      const word = list[i], p = list[i+1]
      ctx.save()
      if (word === 2) quad(p)
      else if (word === 3) triangle(p)
      else if (word === 7) stroke(p)
      else label(p,word === 4)
      ctx.restore()
    }
  }
}

function step(kind = 1, mods = 0, a = 0, b = 0) {
  if (!wasm.leech_wasm_step(now(), kind, mods, a, b)) throw Error('Frame step failed')
  flushCommands()
  const frame = readFrame()
  paint(frame)
  flags = frame.h[1]
  cancelAnimationFrame(wake)
  if (flags & (1 | 4 | 8)) wake = requestAnimationFrame(() => step())
}

function resize() {
  width = Math.max(1180, document.documentElement.clientWidth)
  height = Math.max(760, document.documentElement.clientHeight)
  scale = window.devicePixelRatio || 1
  canvas.style.width = width + 'px'
  canvas.style.height = height + 'px'
  canvas.width = Math.round(width*scale)
  canvas.height = Math.round(height*scale)
}

function bindInput() {
  window.addEventListener('resize', () => { resize(); step(2,0,width*16,height*16) })
  const point = (e, kind) => {
    const rect = canvas.getBoundingClientRect()
    step(kind,0,Math.round((e.clientX-rect.left)*16),Math.round((e.clientY-rect.top)*16))
  }
  canvas.onpointerdown = e => {
    if (!e.isPrimary || e.button) return
    canvas.focus({preventScroll:true})
    canvas.setPointerCapture(e.pointerId)
    point(e,4)
  }
  canvas.onpointermove = e => { if (e.isPrimary) point(e,3) }
  canvas.onpointerup = e => { if (e.isPrimary) point(e,5) }
  canvas.onpointercancel = canvas.onblur = () => step(12)
  canvas.onwheel = e => {
    if (e.ctrlKey || e.metaKey) return
    const unit = e.deltaMode === 1 ? 24 : e.deltaMode === 2 ? height : 1
    point(e,3)
    step(6,0,-e.deltaX*16*unit,-e.deltaY*16*unit)
    if (innerWidth >= width && innerHeight >= height) e.preventDefault()
  }
  function edit(op,text = '') {
    upload(text,(p,n) => wasm.leech_wasm_edit(now(),op,p,n))
    step()
  }
  canvas.onpaste = e => {
    if (!(flags & 64)) return
    e.preventDefault()
    edit(2,e.clipboardData.getData('text/plain').trim())
  }
  canvas.onkeydown = e => {
    if (e.metaKey || e.ctrlKey || e.altKey) return
    const code = {Enter:13,Escape:27,Tab:9,Backspace:8,Delete:127,' ':32}[e.key]
    if ((flags & 64) && e.key === 'Backspace') edit(3)
    else if ((flags & 64) && e.key === 'Delete') edit(4)
    else if ((flags & 64) && [...e.key].length === 1) edit(1,e.key)
    else if (code) step(7,e.shiftKey ? 2 : 0,code)
    else return
    e.preventDefault()
  }
}

function connect() {
  connectButton.disabled = true
  status.textContent = 'Connecting…'
  // The browser offers a second WS protocol because it cannot supply an
  // Authorization header. Credentials stay out of URLs and browser storage.
  const auth = Array.from(encoder.encode(token.value), x => x.toString(16).padStart(2,'0')).join('')
  const endpoint = new URL('/ws', location.href)
  endpoint.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:'
  socket = new WebSocket(endpoint, auth ? ['leech.v1','bearer.'+auth] : [])
  socket.onclose = () => {
    form.hidden = false
    status.textContent = 'Disconnected. Check the token and reconnect.'
    connectButton.disabled = false
  }
  socket.onmessage = event => {
    if (!upload(event.data,wasm.leech_wasm_push_snapshot_json)) {
      const error = JSON.parse(event.data).CommandError
      if (error) window.alert(error.message)
      return
    }
    if (!form.hidden) {
      token.value = ''
      form.hidden = true
      canvas.focus({preventScroll:true})
    }
    step()
  }
}

async function start() {
  const response = await fetch('./leech.wasm')
  if (!response.ok) throw Error('Missing leech.wasm. Run web/build-wasm.sh on the server.')
  const {instance} = await WebAssembly.instantiateStreaming(response)
  wasm = instance.exports
  wasm.__wasm_call_ctors?.()
  resize()
  wasm.leech_wasm_init(width,height)
  bindInput()
  form.onsubmit = e => { e.preventDefault(); connect() }
  connect()
}
start().catch(error => { status.textContent = error.message })
