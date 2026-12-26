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
// Frame flags, and the clip index that stands for no clip.
const ANIMATING = 4, HAS_DEADLINE = 8, MODAL = 64, NO_CLIP = 0xffffffff
let wasm, width, height, scale, frameWake, timerWake, flags = 0, fieldFocused = false

const torrentPicker = document.createElement('input')
torrentPicker.type = 'file'
torrentPicker.accept = '.torrent'
torrentPicker.hidden = true
document.body.appendChild(torrentPicker)
torrentPicker.onchange = async () => {
  const file = torrentPicker.files?.[0]
  torrentPicker.value = ''
  if (!file) return
  await sendTorrentFile(file)
}

async function sendTorrentFile(file) {
  if (socket?.readyState !== WebSocket.OPEN) return
  const bytes = new Uint8Array(await file.arrayBuffer())
  let bin = ''
  for (let i = 0; i < bytes.length; i += 0x8000) {
    bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000))
  }
  const bencode_base64 = btoa(bin)
  socket.send(JSON.stringify({ AddTorrentBytes: { bencode_base64, save_dir: null, sequential: false } }))
}

// Reconnect waits double from the first to the second value (ms).
const RETRY_MIN = 1000, RETRY_MAX = 30000
// The daemon sends several snapshots a second, so a long silence is a dead link
// that TCP has not noticed yet, for example after the computer slept.
const SILENCE = 10000, DIAL_LIMIT = 15000
let socket, credential = '', online = false, known = false, dead = false
let retryIn = RETRY_MIN, retry, watchdog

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
    const size = wasm.transfuse_wasm_take_command_json(0, 0)
    if (!size) break
    const p = reserve('command', size)
    wasm.transfuse_wasm_take_command_json(p, size)
    if (socket?.readyState === WebSocket.OPEN) {
      socket.send(decoder.decode(new Uint8Array(wasm.memory.buffer, p, size)))
    }
  }
  if (!wasm.transfuse_wasm_take_action_json) return
  for (;;) {
    const size = wasm.transfuse_wasm_take_action_json(0, 0)
    if (!size) return
    const p = reserve('action', size)
    wasm.transfuse_wasm_take_action_json(p, size)
    const action = JSON.parse(decoder.decode(new Uint8Array(wasm.memory.buffer, p, size)))
    if (action.kind === 'copy' && action.text) {
      navigator.clipboard?.writeText(action.text).catch(() => {})
    } else if (action.kind === 'open_torrent') {
      torrentPicker.click()
    } else if (action.kind === 'paste_magnet') {
      navigator.clipboard?.readText().then(t => {
        const trimmed = (t || '').trim()
        if (trimmed.startsWith('magnet:?') && wasm.transfuse_wasm_open_magnet_text) {
          upload(trimmed, wasm.transfuse_wasm_open_magnet_text)
          step()
        }
      }).catch(() => {})
    }
  }
}

// Header word, byte stride, copy export suffix. The deck draws no symbol icons
// or images, so those planes stay behind.
const drawn = [[2, 80, 'copy_quads'], [3, 64, 'copy_tris'], [7, 64, 'copy_strokes'], [5, 64, 'copy_runs']]
const planes = [...drawn, [9, 32, 'copy_clips'], [10, 1, 'text_bytes']]

function readFrame() {
  const p = reserve('header', 128)
  wasm.transfuse_wasm_frame_header(p, 32)
  const h = new Uint32Array(wasm.memory.buffer, p, 32).slice()
  if (h[0] !== 2) throw Error('Incompatible ui.web frame')
  const starts = {}
  for (const [word, stride, name] of planes) {
    const count = h[word]
    starts[word] = reserve(name, count * stride)
    if (count && wasm['transfuse_wasm_' + name](starts[word], count) !== count) {
      throw Error('Incomplete frame plane')
    }
  }
  // Never keep a JS view across an allocation or call that can grow memory.
  return { h, starts, view: new DataView(wasm.memory.buffer) }
}

function half(bits) {
  const exp = (bits >> 10) & 31
  const m = bits & 1023
  if (exp === 31) return m ? 0 : bits & 32768 ? -65504 : 65504
  return (bits & 32768 ? -1 : 1) * (exp ? (1 + m / 1024) * 2 ** (exp - 15) : m / 16777216)
}

function srgb(v) {
  const c = Math.min(1, Math.max(0, v))
  return Math.round(255 * (c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055))
}

function paint({ h, starts, view }) {
  const u = p => view.getUint32(p, true)
  // Canvas throws on some non-finite numbers, and one bad instance must not cost the frame.
  const f = p => { const v = view.getFloat32(p, true); return Number.isFinite(v) ? v : 0 }
  const b = p => view.getUint8(p)
  const halfAt = p => half(view.getUint16(p, true))
  const size = p => Math.max(0, halfAt(p))
  const four = p => [f(p), f(p+4), f(p+8), f(p+12)]
  // GPU inks are premultiplied linear colors. Canvas expects straight sRGB.
  // A clear ink has no color of its own, so in a gradient it takes the other end's.
  function ink(p, other = p) {
    const a = Math.min(1, halfAt(p+6))
    const from = a > 0 ? p : other, by = halfAt(from+6)
    if (!(by > 0)) return 'transparent'
    const c = off => srgb(halfAt(from+off) / by)
    return `rgba(${c(0)},${c(2)},${c(4)},${Math.max(0,a)})`
  }
  function ramp(x0, y0, x1, y1, p, q) {
    const g = ctx.createLinearGradient(x0,y0,x1,y1)
    g.addColorStop(0,ink(p,q))
    g.addColorStop(1,ink(q,p))
    return g
  }
  function clipAt(p, radii = 0) {
    const [x,y,w,height] = four(p)
    // All zeros means unclipped. Any other empty rectangle shows nothing.
    if (!x && !y && !w && !height) return
    ctx.beginPath()
    ctx.roundRect(x,y,Math.max(0,w),Math.max(0,height),radii)
    ctx.clip()
  }
  function clipSlot(index) {
    if (index === NO_CLIP) return
    if (index < h[9]) {
      const p = starts[9] + 32 * index
      clipAt(p, four(p+16).map(r => Math.max(0,r)))
    } else {
      ctx.beginPath()
      ctx.clip()
    }
  }
  function quad(p) {
    const [x,y,w,height] = four(p)
    const flags = u(p+36)
    if (flags & 32) clipSlot(flags >>> 16)
    else clipAt(p+16)
    ctx.beginPath()
    ctx.roundRect(x,y,w,height,[0,2,4,6].map(i => size(p+40+i)))
    const gradient = u(p+32) === 5
    if (gradient) {
      const vertical = halfAt(p+72) > 0.5
      ctx.fillStyle = ramp(x,y,vertical ? x : x+w,vertical ? y+height : y,p+56,p+64)
    } else {
      ctx.fillStyle = ink(p+56)
      if (halfAt(p+72) > 0 && halfAt(p+78) > 0) {
        ctx.shadowColor = `rgba(0,0,0,${Math.min(1,halfAt(p+78))})`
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
  // Each corner has its own ink, and the ink between them changes evenly. One
  // gradient along the steepest change draws that. It is exact when two corners
  // share an ink, as they do in every glow, wash and chart fill of the deck.
  function triangle(p) {
    clipSlot(u(p+48))
    const at = [0,8,16].map(o => [f(p+o), f(p+o+4)])
    const inks = [24,32,40].map(o => [0,2,4,6].map(i => halfAt(p+o+i)))
    const apart = (i,j) => inks[i].reduce((sum,v,k) => sum + (inks[j][k]-v)**2, 0)
    let [i,j] = [0,1]
    for (const [m,n] of [[0,2],[1,2]]) if (apart(m,n) > apart(i,j)) [i,j] = [m,n]
    const span = apart(i,j)
    ctx.beginPath()
    for (const [x,y] of at) ctx.lineTo(x,y)
    ctx.closePath()
    if (span > 0) {
      // How far each corner's ink is from ink i towards ink j, then the slope of that.
      const [s0,s1,s2] = inks.map(v => v.reduce((sum,c,k) => sum + (c-inks[i][k])*(inks[j][k]-inks[i][k]), 0) / span)
      const [[ax,ay],[bx,by],[cx,cy]] = at
      const area = (bx-ax)*(cy-ay) - (by-ay)*(cx-ax)
      if (!area) return
      const gx = ((s1-s0)*(cy-ay) - (s2-s0)*(by-ay)) / area
      const gy = ((s2-s0)*(bx-ax) - (s1-s0)*(cx-ax)) / area
      const slope = gx*gx + gy*gy
      const [x,y] = at[i]
      ctx.fillStyle = ramp(x,y,x+gx/slope,y+gy/slope,p+24+8*i,p+24+8*j)
    } else ctx.fillStyle = ink(p+24)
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
    if (u(p+60) === 2) ctx.arc(x,y,Math.max(0,ex),cx,cy,cy < cx)
    else {
      ctx.moveTo(x,y)
      ctx.quadraticCurveTo(cx,cy,ex,ey)
    }
    ctx.stroke()
  }
  function label(p) {
    const [x,y,w,height] = four(p)
    const attr = b(p+43), align = attr & 3
    if (attr & 64) clipSlot(u(p+16))
    else clipAt(p+16)
    const offset = u(p+32), length = u(p+36)
    if (offset + length > h[10] || w <= 0) return
    const text = decoder.decode(new Uint8Array(view.buffer, starts[10]+offset,length))
    const face = b(p+42)
    const points = view.getUint16(p+40, true) / 16
    const weight = [400,500,600,700,400,300][face] || 400
    const family = face === 4 || face === 6 ? 'ui-monospace,monospace' : 'system-ui,sans-serif'
    ctx.font = `${weight} ${points}px ${family}`
    ctx.textAlign = ['left','center','right'][align]
    ctx.fillStyle = `rgba(${b(p+44)},${b(p+45)},${b(p+46)},${b(p+47)/255})`
    ctx.fillText(text, x + align*w/2 + f(p+48), y + height/2 + f(p+52), w)
  }

  ctx.setTransform(scale,0,0,scale,0,0)
  ctx.clearRect(0,0,width,height)
  ctx.textBaseline = 'middle'
  // Preserve paint order within each native band, then draw modal overlays.
  const bands = new Map()
  for (const [word,stride] of drawn) {
    for (let i=0; i<h[word]; i++) {
      const p = starts[word]+i*stride
      let band
      if (word === 5) {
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
      else label(p)
      ctx.restore()
    }
  }
}

// A trap leaves the Wasm instance in an unknown state, so nothing may call it again.
function halt(error) {
  console.error(error)
  dead = true
  hangUp()
  rest()
  ask('The deck stopped working.', 'Reload')
}

function guarded(work) {
  if (dead) return
  try { return work() } catch (error) { halt(error) }
}

function rest() {
  cancelAnimationFrame(frameWake)
  clearTimeout(timerWake)
}

function step(kind = 1, mods = 0, a = 0, b = 0) {
  guarded(() => {
    if (!wasm.transfuse_wasm_step(now(), kind, mods, a, b)) throw Error('Frame step failed')
    flushCommands()
    const frame = readFrame()
    // A move to a screen of another density changes no size, so `resize` does not fire.
    if (scale !== (window.devicePixelRatio || 1)) resize()
    paint(frame)
    flags = frame.h[1]
    fieldFocused = !!(frame.h[14] || frame.h[15])
    rest()
    if (!online) return
    if (flags & ANIMATING) frameWake = requestAnimationFrame(() => step())
    else if (flags & HAS_DEADLINE) {
      const due = (frame.h[16] + frame.h[17] * 2 ** 32) / 1e6
      timerWake = setTimeout(() => step(), Math.min(2 ** 31 - 1, Math.max(1, Math.ceil(due - performance.now()))))
    }
  })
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

const keys = {
  Enter: 13, Escape: 27, Tab: 9, ' ': 32, Backspace: 127, Delete: 63272,
  ArrowUp: 63232, ArrowDown: 63233, ArrowLeft: 63234, ArrowRight: 63235, Home: 63273, End: 63275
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
  // True if a text field had the focus and took the edit.
  function edit(op,text = '') {
    const taken = guarded(() => upload(text,(p,n) => wasm.transfuse_wasm_edit(now(),op,p,n)))
    step()
    return taken
  }
  canvas.ondragover = e => { e.preventDefault() }
  canvas.ondrop = e => {
    e.preventDefault()
    for (const file of e.dataTransfer?.files || []) {
      if (file.name.toLowerCase().endsWith('.torrent')) sendTorrentFile(file)
    }
  }
  canvas.onpaste = e => {
    const text = e.clipboardData.getData('text/plain').trim()
    if (fieldFocused || (flags & MODAL)) {
      e.preventDefault()
      edit(2, text)
    } else if (text.startsWith('magnet:?') && wasm.transfuse_wasm_open_magnet_text) {
      e.preventDefault()
      upload(text, wasm.transfuse_wasm_open_magnet_text)
      step()
    }
  }
  canvas.onkeydown = e => {
    const typing = e.getModifierState('AltGraph')
    if (e.isComposing) return
    const editing = fieldFocused || (flags & MODAL)
    const modBits = (e.metaKey || e.ctrlKey ? 1 : 0) | (e.shiftKey ? 2 : 0) | (e.altKey ? 4 : 0)
    if ((e.metaKey || e.ctrlKey) && !typing) {
      const k = e.key.toLowerCase()
      if (k === 'n' || k === 'o' || k === 'f' || k === ',' || k === '/' || (e.shiftKey && k === 'c')) {
        step(7, modBits, k.codePointAt(0))
        e.preventDefault()
      }
      return
    }
    if (e.altKey && !typing) return
    const code = keys[e.key]
    if (editing && e.key === 'Backspace') edit(3)
    else if (editing && e.key === 'Delete') edit(4)
    else if (editing && [...e.key].length === 1 && edit(1, e.key)) {}
    else if (code) {
      if (!e.repeat || code === 9 || code > 60000) step(7, e.shiftKey ? 2 : 0, code)
    }
    else if (!editing && [...e.key].length === 1) {
      step(7, e.shiftKey ? 2 : 0, e.key.codePointAt(0))
    }
    else return
    e.preventDefault()
  }
}

// Shows the form over an inert deck, so no key or click reaches a dead session.
function ask(message, button = 'Connect') {
  status.textContent = message
  connectButton.textContent = button
  connectButton.disabled = false
  form.hidden = false
  canvas.inert = true
}

// Lets go of the current socket without hearing from it again.
function hangUp() {
  clearTimeout(retry)
  clearTimeout(watchdog)
  online = false
  if (!socket) return
  socket.onclose = socket.onmessage = null
  socket.close()
  socket = undefined
}

function lost() {
  hangUp()
  rest()
  // Without one good session there is no reason to think the token is right.
  if (!known) return ask('Could not connect. Check the token, then connect again.')
  ask('Connection lost. Reconnecting…', 'Connect now')
  // Spread the retries, or every deck returns in the same instant after a restart.
  retry = setTimeout(connect, retryIn * (0.75 + Math.random() / 2))
  retryIn = Math.min(RETRY_MAX, retryIn * 2)
}

function connect() {
  hangUp()
  const endpoint = new URL('/ws', location.href)
  endpoint.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:'
  // The browser offers a second WS protocol because it cannot supply an
  // Authorization header. Credentials stay out of URLs and browser storage.
  socket = new WebSocket(endpoint, credential ? ['transfuse.v1','bearer.'+credential] : [])
  watchdog = setTimeout(lost, DIAL_LIMIT)
  socket.onclose = lost
  socket.onmessage = event => {
    const taken = typeof event.data === 'string'
      && guarded(() => upload(event.data,wasm.transfuse_wasm_push_snapshot_json))
    // What this deck cannot read does not count as a sign of life.
    if (dead || !taken) return
    clearTimeout(watchdog)
    watchdog = setTimeout(lost, SILENCE)
    if (!online) {
      online = known = true
      retryIn = RETRY_MIN
      token.value = ''
      form.hidden = true
      canvas.inert = false
      canvas.focus({preventScroll:true})
    }
    step()
  }
}

function submit(event) {
  event.preventDefault()
  if (dead) return location.reload()
  // After a lost connection an empty field means the token that worked before.
  if (token.value || !known) {
    credential = Array.from(encoder.encode(token.value), x => x.toString(16).padStart(2,'0')).join('')
    known = false
  }
  status.textContent = 'Connecting…'
  connectButton.disabled = true
  connect()
}

async function start() {
  const response = await fetch('./transfuse.wasm')
  if (!response.ok) throw Error('Missing transfuse.wasm. Run web/build-wasm.sh on the server.')
  const {instance} = await WebAssembly.instantiateStreaming(response)
  wasm = instance.exports
  wasm.__wasm_call_ctors?.()
  resize()
  wasm.transfuse_wasm_init(width,height)
  bindInput()
  form.onsubmit = submit
  status.textContent = 'Connecting…'
  connect()
}
start().catch(error => { status.textContent = error.message })
