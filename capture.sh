#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

: "${CAPTURE_URL:?Set CAPTURE_URL}" "${CAPTURE_DIR:?Set CAPTURE_DIR}"
mkdir -p "$CAPTURE_DIR"

run_timed() {
  echo "[timing] $*" >&2
  /usr/bin/time -f 'elapsed=%E exit=%x' -- "$@"
}

RUNTIME_HOME="$HOME/.local/share/omgithub-playwright"
CONFIG="$RUNTIME_HOME/linux.json"

run_timed bash -n capture.sh
run_timed node - "$RUNTIME_HOME" "$CONFIG" <<'EOF'
const fs = require('node:fs')
const path = require('node:path')
const { createRequire } = require('node:module')

const runtime = process.argv[2]
const configPath = process.argv[3]
const url = process.env.CAPTURE_URL
const output = process.env.CAPTURE_DIR
const runtimeRequire = createRequire(path.join(runtime, 'package.json'))
let chromium
try {
  chromium = runtimeRequire('playwright').chromium
} catch (error) {
  console.error('Browser infrastructure unavailable:', error.message)
  process.exit(75)
}

let config = {}
try { config = JSON.parse(fs.readFileSync(configPath, 'utf8')) } catch (error) {
  console.error('Browser infrastructure configuration unavailable:', error.message)
  process.exit(75)
}

if (!process.env.DISPLAY && fs.existsSync(path.join(runtime, 'display'))) {
  process.env.DISPLAY = ':' + fs.readFileSync(path.join(runtime, 'display'), 'utf8').trim()
}

let browser
async function main() {
  try {
    browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 })
  } catch (error) {
    console.error('Browser launch failure:', error.message)
    process.exit(75)
  }

  try {
    for (const [name, width, height] of [['desktop',1440,900], ['mobile',390,844]]) {
      const page = await browser.newPage({ viewport: { width, height }, isMobile: name === 'mobile' })
      const scriptErrors = []
      const failedResponses = []
      page.on('pageerror', error => scriptErrors.push(error.message))
      page.on('response', response => {
        const responseUrl = new URL(response.url())
        if (response.status() >= 400 && responseUrl.origin === new URL(url).origin && responseUrl.pathname !== '/favicon.ico') {
          failedResponses.push(`HTTP ${response.status()} ${response.url()}`)
        }
      })

      let response
      try {
        response = await page.goto(url, { waitUntil: 'load', timeout: 45000 })
      } catch (error) {
        if (/timeout|net::|ERR_|Navigation/i.test(error.message)) {
          console.error('Temporary navigation failure:', error.message)
          process.exitCode = 75
          return
        }
        throw error
      }
      if (!response || !response.ok()) {
        const status = response?.status() || 0
        console.error(`Navigation returned HTTP ${status}`)
        process.exitCode = [0,408,429,500,502,503,504].includes(status) ? 75 : 1
        return
      }

      try {
        await page.waitForFunction(() => {
          const canvas = document.getElementById('game')
          const hud = document.getElementById('hud')
          return canvas && hud && canvas.width > 100 && canvas.height > 100 && hud.offsetWidth > 100 && hud.offsetHeight > 100
        }, null, { timeout: 30000 })
      } catch (error) {
        console.error('Rendering readiness failure:', error.message)
        process.exitCode = 1
        return
      }
      await page.waitForTimeout(1200)

      const rendered = await page.evaluate(() => {
        const canvas = document.getElementById('game')
        const hud = document.getElementById('hud')
        const brand = document.querySelector('.brand')
        if (!canvas || !hud || !brand) return { ok:false, reason:'required render nodes missing' }
        const rect = canvas.getBoundingClientRect()
        const sample = canvas.width > 0 && canvas.height > 0
        return { ok: sample && rect.width > 100 && rect.height > 100, reason: sample ? 'canvas visible' : 'canvas has no pixels' }
      })
      if (!rendered.ok) {
        console.error('Rendering defect:', rendered.reason)
        process.exitCode = 1
        return
      }
      if (scriptErrors.length) {
        console.error('Rendering/script defect:', [...new Set(scriptErrors)].join('; '))
        process.exitCode = 1
        return
      }
      if (failedResponses.length) {
        console.error('Rendering/resource defect:', [...new Set(failedResponses)].join('; '))
        process.exitCode = 1
        return
      }

      await page.screenshot({ path: path.join(output, `final-${name}.png`), timeout: 30000, fullPage: true })
      console.log(`Captured ${name}: ${width}x${height}`)
      await page.close()
    }
  } finally {
    await browser.close().catch(() => {})
  }
}

main().catch(error => {
  console.error('Capture script defect:', error.message)
  process.exitCode = error.name === 'TimeoutError' ? 75 : 1
  browser?.close().catch(() => {})
})
EOF
