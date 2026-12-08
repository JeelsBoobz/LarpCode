#!/usr/bin/env bun
// Rewrites the workspace manifests so a Termux/Android build can resolve the
// bionic OpenTUI natives.
//
// Upstream pins @opentui/core to the glibc release, which has no Android
// binary. The Android line uses @androidtui/* (an OpenTUI rebuild for
// aarch64-bionic). Both rewrites are kept out of the committed manifests on
// purpose: the Windows/macOS/Linux release jobs must keep resolving upstream
// OpenTUI.
//
// usage:
//   bun script/termux/manifest.ts apply    # rewrite package.json + bunfig.toml
//   bun script/termux/manifest.ts check    # exit 1 when the tree is not prepared
//   bun script/termux/manifest.ts print    # emit the resolved pins
//
// The rewrite is idempotent: running it twice produces the same bytes.

import { readFileSync, writeFileSync } from "node:fs"
import path from "node:path"

const root = path.resolve(import.meta.dir, "..", "..")
const pins = JSON.parse(readFileSync(path.join(root, "termux.json"), "utf8")) as {
  androidtui: string
  bunTermux: string
  assetKey: string
}
const opentui = pins.androidtui
const alias = (name: string) => `npm:@androidtui/${name}@${opentui}`
const catalogKeys = ["core", "keymap", "solid"] as const

type PackageJson = {
  workspaces?: { catalog?: Record<string, string> }
  overrides?: Record<string, string>
  optionalDependencies?: Record<string, string>
}

const readPackageJson = (): PackageJson => JSON.parse(readFileSync(path.join(root, "package.json"), "utf8"))

function applyPackageJson(): string[] {
  const pkg = readPackageJson()
  const notes: string[] = []
  pkg.workspaces ??= {}
  pkg.workspaces.catalog ??= {}
  for (const key of catalogKeys) {
    const name = `@opentui/${key}`
    const want = alias(key)
    if (pkg.workspaces.catalog[name] !== want) {
      notes.push(`catalog ${name}: ${pkg.workspaces.catalog[name] ?? "<none>"} -> ${want}`)
      pkg.workspaces.catalog[name] = want
    }
  }
  // Keep the literal upstream key so Bun embeds the native package under the
  // name OpenTUI's loader looks for, but resolve it through the fork.
  const nativeKey = "@opentui/core-android-arm64"
  const nativeWant = `npm:@androidtui/core-android-arm64@${opentui}`
  pkg.overrides ??= {}
  pkg.optionalDependencies ??= {}
  for (const stale of ["@androidtui/core-android-arm64"]) {
    if (pkg.overrides[stale] !== undefined) {
      delete pkg.overrides[stale]
      notes.push(`overrides ${stale}: removed stale alias`)
    }
    if (pkg.optionalDependencies[stale] !== undefined) {
      delete pkg.optionalDependencies[stale]
      notes.push(`optionalDependencies ${stale}: removed stale alias`)
    }
  }
  if (pkg.overrides[nativeKey] !== nativeWant) {
    notes.push(`overrides ${nativeKey}: ${pkg.overrides[nativeKey] ?? "<none>"} -> ${nativeWant}`)
    pkg.overrides[nativeKey] = nativeWant
  }
  if (pkg.optionalDependencies[nativeKey] !== nativeWant) {
    notes.push(`optionalDependencies ${nativeKey}: ${pkg.optionalDependencies[nativeKey] ?? "<none>"} -> ${nativeWant}`)
    pkg.optionalDependencies[nativeKey] = nativeWant
  }
  if (notes.length) writeFileSync(path.join(root, "package.json"), JSON.stringify(pkg, null, 2) + "\n")
  return notes
}

function applyBunfig(): string[] {
  const file = path.join(root, "bunfig.toml")
  const text = readFileSync(file, "utf8")
  const missing = ["core", "core-android-arm64", "solid", "keymap"]
    .map((name) => `@androidtui/${name}`)
    .filter((name) => !text.includes(`"${name}"`))
  if (!missing.length) return []
  // The 3-day minimumReleaseAge gate would reject a freshly published
  // @androidtui release, so those names are explicitly excluded.
  const line = text.split("\n").find((l) => l.startsWith("minimumReleaseAgeExcludes = ["))
  if (!line) throw new Error("bunfig.toml has no minimumReleaseAgeExcludes line")
  const patched = line.replace(
    "minimumReleaseAgeExcludes = [",
    `minimumReleaseAgeExcludes = [${missing.map((name) => `"${name}"`).join(", ")}, `,
  )
  writeFileSync(file, text.replace(line, patched))
  return missing.map((name) => `bunfig minimumReleaseAgeExcludes: added ${name}`)
}

function drift(): string[] {
  const pkg = readPackageJson()
  const problems: string[] = []
  for (const key of catalogKeys) {
    const want = alias(key)
    if (pkg.workspaces?.catalog?.[`@opentui/${key}`] !== want) problems.push(`catalog @opentui/${key} is not ${want}`)
  }
  const nativeKey = "@opentui/core-android-arm64"
  const nativeWant = `npm:@androidtui/core-android-arm64@${opentui}`
  if (pkg.overrides?.[nativeKey] !== nativeWant) problems.push(`overrides ${nativeKey} is not ${nativeWant}`)
  if (pkg.optionalDependencies?.[nativeKey] !== nativeWant)
    problems.push(`optionalDependencies ${nativeKey} is not ${nativeWant}`)
  const bunfig = readFileSync(path.join(root, "bunfig.toml"), "utf8")
  if (!bunfig.includes(`"@androidtui/core-android-arm64"`)) problems.push("bunfig.toml misses the @androidtui excludes")
  return problems
}

const command = process.argv[2] ?? "apply"

if (command === "print") {
  console.log(
    JSON.stringify(
      {
        androidtui: opentui,
        bunTermux: pins.bunTermux,
        assetKey: pins.assetKey,
        assets: Object.fromEntries(catalogKeys.map((key) => [`@opentui/${key}`, alias(key)])),
      },
      null,
      2,
    ),
  )
} else if (command === "check") {
  const problems = drift()
  if (problems.length) {
    console.error("termux manifest is not prepared:\n  " + problems.join("\n  "))
    process.exit(1)
  }
  console.log(`termux manifest pinned to @androidtui/${opentui}`)
} else if (command === "apply") {
  const notes = [...applyPackageJson(), ...applyBunfig()]
  const problems = drift()
  if (problems.length) {
    console.error("termux manifest rewrite incomplete:\n  " + problems.join("\n  "))
    process.exit(1)
  }
  console.log(notes.length ? notes.join("\n") : `termux manifest already pinned to @androidtui/${opentui}`)
} else {
  console.error(`unknown command: ${command}`)
  process.exit(2)
}
