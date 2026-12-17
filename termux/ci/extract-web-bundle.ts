#!/usr/bin/env bun
// extract-web-bundle.ts — recover the Rune Web bundle upstream embeds in its
// own CLI binary, so an opencode-bionic stable build can embed the same web UI.
//
// Upstream replaced the old Vite packages/app web UI with "Rune Web", a
// Rust/wasm build of packages/desktop/apps/web. That toolchain is not
// reproducible inside termux-docker, but the exact bundle is present in the
// binary upstream ships, embedded as one AppArchive file (see
// packages/cli/src/app-archive.ts): a little-endian u32 index length, a JSON
// index of each asset's [offset, length], then the brotli-compressed bodies.
//
// Usage: bun extract-web-bundle.ts <opencode-binary> <out-dir> <index-html-offset>
//   <index-html-offset> is the byte offset of `"index.html":[` in the binary
//   (find it with: grep -abo '"index.html":\\[' <binary> | head -1 | cut -d: -f1).
//
// Streams only the archive region; never loads the whole (hundreds of MB) binary.

import { brotliDecompressSync } from "node:zlib"
import { mkdir } from "node:fs/promises"
import path from "node:path"

const [binPath, outDir, offArg] = process.argv.slice(2)
if (!binPath || !outDir || !offArg) {
  console.error("usage: extract-web-bundle.ts <opencode-binary> <out-dir> <index-html-offset>")
  process.exit(2)
}
const needleOff = Number(offArg)
if (!Number.isFinite(needleOff) || needleOff <= 0) {
  console.error(`error: bad index.html offset: ${offArg}`)
  process.exit(2)
}

const REQUIRED = ["index.html", "boot.js", "app.js", "app_bg.wasm"] as const
const f = Bun.file(binPath)

// The JSON index sits just before the `"index.html"` key and holds no nested
// braces (values are two-element arrays), so the last `{` before the needle is
// the index start. Read a bounded window around the needle.
const winStart = Math.max(0, needleOff - 6_000_000)
const winEnd = Math.min(f.size, needleOff + 262_144)
const win = new Uint8Array(await f.slice(winStart, winEnd).arrayBuffer())
const needleLocal = needleOff - winStart

let brace = -1
for (let i = needleLocal - 1; i >= 4; i--) {
  if (win[i] === 0x7b) { brace = i; break }
}
if (brace < 0) throw new Error("could not locate the AppArchive index start")

const view = new DataView(win.buffer, win.byteOffset, win.byteLength)
const indexLen = view.getUint32(brace - 4, true)
if (indexLen <= 0 || brace + indexLen > win.length) throw new Error(`implausible index length ${indexLen}`)
const indexJson = new TextDecoder().decode(win.subarray(brace, brace + indexLen))
const index: Record<string, [number, number]> = JSON.parse(indexJson)
for (const a of REQUIRED) if (!index[a]) throw new Error(`AppArchive index missing required asset ${a}`)

const jsonStartAbs = winStart + brace
let bodyEnd = 0
for (const [, [o, l]] of Object.entries(index)) bodyEnd = Math.max(bodyEnd, o + l)
const archive = new Uint8Array(await f.slice(jsonStartAbs - 4, jsonStartAbs + indexLen + bodyEnd).arrayBuffer())

const body = 4 + indexLen
await Bun.$`rm -rf ${outDir}`.quiet()
let bytes = 0
for (const [key, [off, len]] of Object.entries(index)) {
  const raw = brotliDecompressSync(archive.subarray(body + off, body + off + len))
  const dest = path.join(outDir, key)
  await mkdir(path.dirname(dest), { recursive: true })
  await Bun.write(dest, raw)
  bytes += raw.length
}
console.log(`→ extracted ${Object.keys(index).length} assets (${(bytes / 1_048_576).toFixed(1)} MiB) to ${outDir}`)