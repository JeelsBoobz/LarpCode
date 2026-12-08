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

function prefixBins(name: string): string[] {
  const prefix = process.env.PREFIX
  if (!prefix) return []
  return [path.join(prefix, "bin", name)]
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
  const env = process.env.LARPCODE_CURL_IMPERSONATE?.trim()
  // Same disable values the fetch resolver accepts, so the doctor report does
  // not advertise a binary the runtime deliberately ignores.
  if (env === "" || env === "0" || env?.toLowerCase() === "none") return undefined
  // The bundled Windows build is `curl-impersonate.exe`; Termux/Linux builds
  // are `curl-impersonate` (no suffix). Check both so the detector and the
  // fetch resolver agree on every platform.
  const names =
    process.platform === "win32"
      ? ["curl-impersonate.exe", "curl-impersonate"]
      : ["curl-impersonate", "curl-impersonate.exe"]
  const prefix = process.env.PREFIX
  const candidates = [
    env,
    ...names.map((name) => findBundled("deps", "impersonate", name)),
    ...(prefix
      ? names.flatMap((name) => [
          ...prefixBins(name),
          // install-termux.sh places the Android build here.
          path.join(prefix, "lib", "larpcode", "deps", "impersonate", name),
        ])
      : []),
  ]
  const wrappers = ["curl_chrome116", "curl_chrome120", "curl_chrome131", "curl_chrome136"]
  return firstFile(candidates) ?? findOnPath([...names, ...wrappers])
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
        : "Optional. Install it with the Termux installer (or set LARPCODE_CURL_IMPERSONATE); without it opencode.ai requests use native TLS.",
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
