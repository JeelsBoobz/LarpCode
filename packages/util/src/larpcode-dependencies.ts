import { existsSync, statSync } from "node:fs"
import path from "node:path"

// Shared optional-dependency probes. The CLI doctor, the server-side LarpCode
// settings endpoint, and the TUI warning surface all read this so the wording
// and detection strategy stay identical.

export type DependencyID = "warp" | "tor" | "impersonate"

export type Dependency = {
  id: DependencyID
  name: string
  installed: boolean
  path?: string
  detail: string
  hint: string
}

export type Proxy = {
  configured: boolean
  value?: string
}

export type Report = {
  dependencies: Dependency[]
  proxy: Proxy
  missing: number
}

const PREFIX = process.env.PREFIX

function prefixBins(name: string): string[] {
  if (!PREFIX) return []
  return [path.join(PREFIX, "bin", name)]
}

function firstFile(candidates: ReadonlyArray<string | undefined>): string | undefined {
  for (const candidate of candidates) {
    if (!candidate) continue
    if (existsSync(candidate)) return candidate
  }
  return undefined
}

export function findWarp(): string | undefined {
  const env = process.env.LARPCODE_WARP_BIN?.trim() || process.env.WARP_CLI?.trim()
  return (
    firstFile([env, ...prefixBins("warp-cli"), ...prefixBins("wgcf"), ...prefixBins("warp-svc")]) ??
    findOnPath(["warp-cli", "wgcf", "warp"])
  )
}

export function findTor(): string | undefined {
  const env = process.env.LARPCODE_TOR_BIN?.trim()
  const bundled = findBundled("deps", "tor", "tor")
  return (
    firstFile([env, bundled, ...prefixBins("tor")]) ??
    findOnPath(["tor"])
  )
}

export function findImpersonate(): string | undefined {
  return (
    findBundled("deps", "impersonate", "curl-impersonate") ??
    firstFile(prefixBins("curl-impersonate")) ??
    findOnPath(["curl-impersonate", "curl_chrome116", "curl_chrome120"])
  )
}

export function findBundled(...parts: string[]): string | undefined {
  let directory = path.dirname(process.execPath)
  for (let index = 0; index < 6; index++) {
    const candidate = path.join(directory, ...parts)
    if (existsSync(candidate)) return candidate
    const parent = path.dirname(directory)
    if (parent === directory) break
    directory = parent
  }
  return undefined
}

export function findOnPath(names: ReadonlyArray<string>): string | undefined {
  const directories = (process.env.PATH ?? "").split(path.delimiter).filter(Boolean)
  for (const directory of directories) {
    for (const name of names) {
      const candidate = path.join(directory, name)
      if (isFile(candidate)) return candidate
    }
  }
  return undefined
}

export function proxyValue(): string | undefined {
  return (
    process.env.HTTPS_PROXY ??
    process.env.https_proxy ??
    process.env.HTTP_PROXY ??
    process.env.http_proxy ??
    process.env.ALL_PROXY ??
    process.env.all_proxy
  )
}

export function redactProxy(value: string): string {
  try {
    const url = new URL(value)
    if (url.username || url.password) {
      url.username = "***"
      url.password = "***"
    }
    return url.toString()
  } catch {
    return value
  }
}

export function inspect(): Report {
  const warp = findWarp()
  const tor = findTor()
  const impersonate = findImpersonate()
  const proxy = proxyValue()
  const dependencies: Dependency[] = [
    {
      id: "warp",
      name: "Cloudflare WARP",
      installed: Boolean(warp),
      path: warp,
      detail: warp ?? "WARP command not found (expected warp-cli-compatible command in PATH/PREFIX).",
      hint: warp
        ? "Auto-rotate can reset your egress IP through the WARP-compatible command."
        : "Install/provide a warp-cli-compatible command (or set LARPCODE_WARP_BIN) to rotate egress IP automatically on Termux.",
    },
    {
      id: "tor",
      name: "Tor",
      installed: Boolean(tor),
      path: tor,
      detail: tor ?? "Tor binary not found in PATH/PREFIX.",
      hint: tor
        ? "Deep resets can rotate a Tor circuit when Tor routing is enabled."
        : "Install Tor on Termux (`pkg install tor`) or set LARPCODE_TOR_BIN.",
    },
    {
      id: "impersonate",
      name: "curl-impersonate",
      installed: Boolean(impersonate),
      path: impersonate,
      detail: impersonate ?? "curl-impersonate not found.",
      hint: impersonate
        ? "opencode.ai requests can carry a browser TLS fingerprint."
        : "Optional. opencode.ai requests fall back to native TLS when curl-impersonate is unavailable.",
    },
  ]
  return {
    dependencies,
    proxy: proxy ? { configured: true, value: redactProxy(proxy) } : { configured: false },
    missing: dependencies.filter((dependency) => !dependency.installed).length,
  }
}

export function isFile(file: string): boolean {
  try {
    return statSync(file).isFile()
  } catch {
    return false
  }
}
