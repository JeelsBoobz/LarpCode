#!/usr/bin/env bun
// Stages the Termux/Android release assets and writes the update feed.
//
// Produces, in --out:
//   larpcode-android-arm64   the bionic binary
//   install-termux.sh        installer with this repository baked in
//   cli.json                 standalone update manifest (updater feed)
//   SHA256SUMS               checksums of everything above
//
// When the same tag already published a cli.json (for example the Windows
// standalone CLI), pass --merge <path> to keep those platform entries and add
// android-arm64 next to them. The feed only ever describes one version.
//
// usage:
//   bun script/termux/assets.ts --binary dist/termux/larpcode-android-arm64 \
//     --out dist/release-termux --repository owner/repo [--tag v1.0.3] \
//     [--merge existing/cli.json]

import { createHash } from "node:crypto"
import { chmod, copyFile, mkdir, readFile, readdir, rm, stat, writeFile } from "node:fs/promises"
import path from "node:path"

const root = path.resolve(import.meta.dir, "..", "..")
process.chdir(root)

const args = process.argv.slice(2)
const option = (name: string) => {
  const index = args.indexOf(`--${name}`)
  return index === -1 ? undefined : args[index + 1]
}

const pins = JSON.parse(await readFile("termux.json", "utf8")) as {
  assetKey: string
}
const version = (option("version") ?? (await readFile("VERSION", "utf8")).trim()).replace(/^v/, "")
if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error(`version must be semver-like, got ${version}`)

const repository = option("repository") ?? process.env.GITHUB_REPOSITORY
if (!repository || !/^[^/]+\/[^/]+$/.test(repository)) throw new Error("set --repository owner/name or GITHUB_REPOSITORY")

const tag = option("tag") ?? `v${version}`
if (tag !== `v${version}`) throw new Error(`tag ${tag} does not match VERSION v${version}`)

const binary = path.resolve(option("binary") ?? "dist/termux/larpcode-android-arm64")
const out = path.resolve(option("out") ?? "dist/release-termux")
const mergeWith = option("merge")

const binaryName = "larpcode-android-arm64"
const installerName = "install-termux.sh"
const feedName = "cli.json"

const size = (await stat(binary)).size
if (size < 100 * 1024 * 1024) throw new Error(`binary is suspiciously small: ${size} bytes`)

await rm(out, { recursive: true, force: true })
await mkdir(out, { recursive: true })
await copyFile(binary, path.join(out, binaryName))
await chmod(path.join(out, binaryName), 0o755)

const installer = (await readFile("script/termux/install.sh", "utf8")).replaceAll("__LARPCODE_REPOSITORY__", repository)
if (installer.includes("__LARPCODE_REPOSITORY__")) throw new Error("installer repository placeholder was not replaced")
// The published copy runs under Termux, same as the source script.
await writeFile(path.join(out, installerName), installer)
await chmod(path.join(out, installerName), 0o755)

const sha256 = async (file: string) =>
  createHash("sha256")
    .update(await readFile(file))
    .digest("hex")

const binarySha = await sha256(path.join(out, binaryName))

type Manifest = {
  version: string
  assets: Record<string, { url: string; sha256: string }>
}
const assets: Manifest["assets"] = {}
if (mergeWith) {
  const existing = JSON.parse(await readFile(mergeWith, "utf8")) as Partial<Manifest>
  if (existing.version !== version)
    throw new Error(`existing feed is for ${existing.version}, this build is ${version}`)
  Object.assign(assets, existing.assets ?? {})
}
assets[pins.assetKey] = {
  url: `https://github.com/${repository}/releases/download/${tag}/${binaryName}`,
  sha256: binarySha,
}

const manifest: Manifest = { version, assets }
for (const [key, asset] of Object.entries(manifest.assets)) {
  if (!asset.url.startsWith("https://")) throw new Error(`asset ${key} url is not https`)
  if (!/^[0-9a-f]{64}$/.test(asset.sha256)) throw new Error(`asset ${key} sha256 is malformed`)
}
await writeFile(path.join(out, feedName), JSON.stringify(manifest, null, 2) + "\n")

const names = (await readdir(out, { withFileTypes: true }))
  .filter((entry) => entry.isFile() && entry.name !== "SHA256SUMS")
  .map((entry) => entry.name)
  .sort()
const sums = await Promise.all(names.map(async (name) => `${await sha256(path.join(out, name))}  ${name}`))
await writeFile(path.join(out, "SHA256SUMS"), sums.join("\n") + "\n")

// Read the feed back: a typo here ships an updater that refuses to install.
const written = JSON.parse(await readFile(path.join(out, feedName), "utf8")) as Manifest
if (written.version !== version) throw new Error("cli.json has the wrong version")
if (written.assets[pins.assetKey]?.sha256 !== binarySha) throw new Error("cli.json has the wrong binary sha256")
if (!written.assets[pins.assetKey]?.url.endsWith(`/${tag}/${binaryName}`)) throw new Error("cli.json has the wrong url")

console.log(`termux release assets for LarpCode ${version} (${tag}) @ ${repository}:`)
for (const line of sums) {
  const [hash, name] = line.split("  ")
  const bytes = (await stat(path.join(out, name!))).size
  console.log(`  ${name}  ${(bytes / 1024 / 1024).toFixed(1)} MB  ${hash!.slice(0, 12)}…`)
}
console.log(`  platforms in feed: ${Object.keys(written.assets).join(", ")}`)
