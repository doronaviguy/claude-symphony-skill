#!/usr/bin/env node
/**
 * Deterministic studio-grade video & asset renderer for linear-worker.
 * Zero external npm dependencies — drives headless Chrome over native CDP WebSocket
 * and pipes 1920x1080 PNG frames directly to ffmpeg.
 *
 * Usage:
 *   node demo/render/render.mjs                     # Render MP4, GIF, and poster.png
 *   node demo/render/render.mjs --stills-only DIR   # Render key verification stills to DIR
 */

import { spawn, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const DEMO_DIR = path.resolve(__dirname, '..');
const SCENE_HTML = path.join(__dirname, 'scene.html');

const FPS = 30;
const LOGICAL_WIDTH = 1280;
const LOGICAL_HEIGHT = 720;
const DPR = 1.5; // 1280x720 @ 1.5x => exact 1920x1080 Full HD

const POSTER_TIME = 3.8;
const KEY_STILLS = [
  { name: '01-hero-poster.png', t: 3.8 },
  { name: '02-onboarding-multi-agent.png', t: 10.6 },
  { name: '03-pick-issue.png', t: 17.5 },
  { name: '04-worktree-pr.png', t: 26.2 },
  { name: '05a-review-blocking.png', t: 29.8 },
  { name: '05b-review-approved.png', t: 35.1 },
  { name: '06-shipped-synced.png', t: 40.3 },
  { name: '07-workflows-finale.png', t: 45.2 },
];

function findChrome() {
  const candidates = [
    process.env.CHROME_PATH,
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Chromium.app/Contents/MacOS/Chromium',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
  ].filter(Boolean);

  for (const p of candidates) {
    if (fs.existsSync(p)) return p;
  }

  // Fallback: Playwright cached Chrome for Testing on macOS
  const pwCache = path.join(os.homedir(), 'Library', 'Caches', 'ms-playwright');
  if (fs.existsSync(pwCache)) {
    for (const entry of fs.readdirSync(pwCache)) {
      if (!entry.startsWith('chromium-')) continue;
      for (const arch of ['chrome-mac-arm64', 'chrome-mac']) {
        const bin = path.join(
          pwCache,
          entry,
          arch,
          'Google Chrome for Testing.app',
          'Contents',
          'MacOS',
          'Google Chrome for Testing'
        );
        if (fs.existsSync(bin)) return bin;
      }
    }
  }

  throw new Error('Could not find Chrome/Chromium. Set CHROME_PATH environment variable.');
}

class CDPClient {
  constructor(wsUrl) {
    this.ws = new WebSocket(wsUrl);
    this.nextId = 1;
    this.pending = new Map();
    this.listeners = new Map();

    this.ready = new Promise((resolve, reject) => {
      this.ws.addEventListener('open', resolve);
      this.ws.addEventListener('error', reject);
    });

    this.ws.addEventListener('message', (event) => {
      const msg = JSON.parse(event.data);
      if (msg.id && this.pending.has(msg.id)) {
        const { resolve, reject } = this.pending.get(msg.id);
        this.pending.delete(msg.id);
        if (msg.error) reject(new Error(`${msg.error.message} (${msg.error.code})`));
        else resolve(msg.result);
      } else if (msg.method && this.listeners.has(msg.method)) {
        for (const fn of this.listeners.get(msg.method)) fn(msg.params);
      }
    });
  }

  async send(method, params = {}, sessionId = undefined) {
    await this.ready;
    const id = this.nextId++;
    const payload = { id, method, params };
    if (sessionId) payload.sessionId = sessionId;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify(payload));
    });
  }

  once(method) {
    return new Promise((resolve) => {
      if (!this.listeners.has(method)) this.listeners.set(method, new Set());
      const wrapper = (params) => {
        this.listeners.get(method).delete(wrapper);
        resolve(params);
      };
      this.listeners.get(method).add(wrapper);
    });
  }

  close() {
    try { this.ws.close(); } catch {}
  }
}

async function launchBrowser() {
  const chromePath = findChrome();
  const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linear-worker-render-'));
  const proc = spawn(
    chromePath,
    [
      '--headless=new',
      '--disable-gpu',
      '--no-sandbox',
      '--disable-dev-shm-usage',
      '--hide-scrollbars',
      '--mute-audio',
      '--force-color-profile=srgb',
      '--remote-debugging-port=0',
      `--user-data-dir=${userDataDir}`,
      'about:blank',
    ],
    { stdio: ['ignore', 'pipe', 'pipe'] }
  );

  const wsUrl = await new Promise((resolve, reject) => {
    let stderr = '';
    const timer = setTimeout(() => reject(new Error(`Chrome launch timeout:\n${stderr}`)), 15000);
    proc.stderr.on('data', (chunk) => {
      stderr += chunk.toString();
      const match = stderr.match(/DevTools listening on (ws:\/\/[^\s]+)/);
      if (match) {
        clearTimeout(timer);
        resolve(match[1]);
      }
    });
    proc.on('exit', (code) => {
      clearTimeout(timer);
      reject(new Error(`Chrome exited early (${code}):\n${stderr}`));
    });
  });

  const browserCdp = new CDPClient(wsUrl);
  const { targetId } = await browserCdp.send('Target.createTarget', { url: 'about:blank' });

  // Connect directly to the page target WebSocket for clean Page/Runtime/Emulation calls
  const port = new URL(wsUrl).port;
  const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
  const pageTarget = targets.find((t) => t.id === targetId) || targets.find((t) => t.type === 'page');
  if (!pageTarget?.webSocketDebuggerUrl) {
    throw new Error('Could not find page target WebSocket URL');
  }

  const page = new CDPClient(pageTarget.webSocketDebuggerUrl);
  await page.send('Page.enable');
  await page.send('Runtime.enable');
  await page.send('Emulation.setDeviceMetricsOverride', {
    width: LOGICAL_WIDTH,
    height: LOGICAL_HEIGHT,
    deviceScaleFactor: DPR,
    mobile: false,
  });

  const loaded = page.once('Page.loadEventFired');
  await page.send('Page.navigate', { url: pathToFileURL(SCENE_HTML).href });
  await loaded;

  // Ensure fonts and initial layout are ready
  await page.send('Runtime.evaluate', {
    expression: 'document.fonts.ready.then(() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))))',
    awaitPromise: true,
  });

  const cleanup = () => {
    page.close();
    browserCdp.close();
    try { proc.kill('SIGKILL'); } catch {}
    try { fs.rmSync(userDataDir, { recursive: true, force: true }); } catch {}
  };

  return { page, cleanup };
}

async function captureFrame(page, t) {
  await page.send('Runtime.evaluate', {
    expression: `window.renderAt(${t.toFixed(4)}); new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))`,
    awaitPromise: true,
  });
  const { data } = await page.send('Page.captureScreenshot', {
    format: 'png',
    optimizeForSpeed: true,
  });
  return Buffer.from(data, 'base64');
}

function writeBuffer(stream, buf) {
  return new Promise((resolve, reject) => {
    if (stream.write(buf)) {
      resolve();
      return;
    }
    const onDrain = () => {
      stream.off('error', onError);
      resolve();
    };
    const onError = (err) => {
      stream.off('drain', onDrain);
      reject(err);
    };
    stream.once('drain', onDrain);
    stream.once('error', onError);
  });
}

async function renderStills(page, outDir) {
  fs.mkdirSync(outDir, { recursive: true });
  for (const s of KEY_STILLS) {
    const isPoster = s.name.includes('poster');
    await page.send('Runtime.evaluate', { expression: `window.setPosterMode(${isPoster})` });
    const png = await captureFrame(page, s.t);
    const dest = path.join(outDir, s.name);
    fs.writeFileSync(dest, png);
    console.log(`  still: ${dest} (t=${s.t}s, ${(png.length / 1024).toFixed(0)} KB)`);
  }
  await page.send('Runtime.evaluate', { expression: 'window.setPosterMode(false)' });
}

async function renderAll(page) {
  const { result } = await page.send('Runtime.evaluate', {
    expression: 'window.TOTAL_DURATION',
    returnByValue: true,
  });
  const duration = Number(result.value) || 36.5;
  const totalFrames = Math.ceil(duration * FPS);

  const mp4Path = path.join(DEMO_DIR, 'linear-worker-demo.mp4');
  const gifPath = path.join(DEMO_DIR, 'linear-worker-demo.gif');
  const posterPath = path.join(DEMO_DIR, 'poster.png');

  console.log(`Rendering poster.png (t=${POSTER_TIME}s)...`);
  await page.send('Runtime.evaluate', { expression: 'window.setPosterMode(true)' });
  const posterPng = await captureFrame(page, POSTER_TIME);
  fs.writeFileSync(posterPath, posterPng);
  await page.send('Runtime.evaluate', { expression: 'window.setPosterMode(false)' });
  console.log(`  poster: ${posterPath} (${(posterPng.length / 1024).toFixed(0)} KB)`);

  console.log(`Rendering ${totalFrames} frames (${duration}s @ ${FPS}fps, 1920x1080) -> ${mp4Path}`);
  const ff = spawn(
    'ffmpeg',
    [
      '-y',
      '-f', 'image2pipe',
      '-vcodec', 'png',
      '-framerate', String(FPS),
      '-i', '-',
      '-c:v', 'libx264',
      '-preset', 'slow',
      '-crf', '20',
      '-pix_fmt', 'yuv420p',
      '-movflags', '+faststart',
      mp4Path,
    ],
    { stdio: ['pipe', 'ignore', 'pipe'] }
  );

  let ffStderr = '';
  ff.stderr.on('data', (d) => { ffStderr += d.toString(); });

  const startTs = Date.now();
  for (let i = 0; i < totalFrames; i++) {
    const t = i / FPS;
    const png = await captureFrame(page, t);
    await writeBuffer(ff.stdin, png);
    if ((i + 1) % 150 === 0 || i === totalFrames - 1) {
      const elapsed = ((Date.now() - startTs) / 1000).toFixed(1);
      console.log(`  frame ${i + 1}/${totalFrames} (${(((i + 1) / totalFrames) * 100).toFixed(0)}%) - ${elapsed}s`);
    }
  }
  ff.stdin.end();

  await new Promise((resolve, reject) => {
    ff.on('close', (code) => {
      if (code === 0) resolve();
      else reject(new Error(`ffmpeg mp4 failed (${code}):\n${ffStderr}`));
    });
  });

  const mp4Size = fs.statSync(mp4Path).size;
  console.log(`  mp4 done: ${(mp4Size / (1024 * 1024)).toFixed(2)} MB`);

  buildGifFromMp4(mp4Path, gifPath);
}

function buildGifFromMp4(mp4Path, gifPath) {
  // Palette-optimized README GIF (860px wide, 10fps, 96 colors -> crisp & <= 4MB for GitHub)
  console.log(`Generating optimized README GIF -> ${gifPath}`);
  const palettePath = path.join(os.tmpdir(), `lw-palette-${Date.now()}.png`);
  const gifFilter = 'fps=10,scale=860:-1:flags=lanczos';

  const p1 = spawnSync(
    'ffmpeg',
    ['-y', '-i', mp4Path, '-vf', `${gifFilter},palettegen=max_colors=96:stats_mode=diff`, palettePath],
    { encoding: 'utf8' }
  );
  if (p1.status !== 0) throw new Error(`ffmpeg palettegen failed:\n${p1.stderr}`);

  const p2 = spawnSync(
    'ffmpeg',
    [
      '-y',
      '-i', mp4Path,
      '-i', palettePath,
      '-lavfi', `${gifFilter} [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle`,
      '-loop', '0',
      gifPath,
    ],
    { encoding: 'utf8' }
  );
  try { fs.unlinkSync(palettePath); } catch {}
  if (p2.status !== 0) throw new Error(`ffmpeg paletteuse failed:\n${p2.stderr}`);

  const gifSize = fs.statSync(gifPath).size;
  console.log(`  gif done: ${(gifSize / (1024 * 1024)).toFixed(2)} MB`);
}

async function main() {
  const args = process.argv.slice(2);
  if (args.includes('--gif-only')) {
    buildGifFromMp4(
      path.join(DEMO_DIR, 'linear-worker-demo.mp4'),
      path.join(DEMO_DIR, 'linear-worker-demo.gif')
    );
    return;
  }

  const stillsIdx = args.indexOf('--stills-only');

  const { page, cleanup } = await launchBrowser();
  try {
    if (stillsIdx !== -1) {
      const outDir = args[stillsIdx + 1] || path.join(DEMO_DIR, 'stills');
      console.log(`Capturing key stills to ${outDir}...`);
      await renderStills(page, outDir);
    } else {
      await renderAll(page);
    }
  } finally {
    cleanup();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
