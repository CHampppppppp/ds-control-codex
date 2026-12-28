#!/usr/bin/env node
// test-slim: the whole Swift suite in about as many xctest processes as the machine has cores. `swift test` runs every
// test one after another in one process; `swift test --parallel` starts a process per test, and starting the bundle
// ~1700 times costs more than it saves. This splits whole test classes over the cores instead: inside a class tests
// still run in order in one process, as under `swift test`, so a class's setUp / shared state is the same.
//
//   node scripts/swift-test-fast.mjs              build the tests, then run them
//   node scripts/swift-test-fast.mjs --skip-build run what is built
//   node scripts/swift-test-fast.mjs -O           the same with the Swift optimizer on (its own .build-o folder)
//   … --only DSBaseTests,XPlatRulesTests          only these test targets
//   … --log <file>                                also keep everything the tests print
//
// Each run keeps the classes' times in the build folder and balances the next run by them (by test count the first
// time). Exit status 1 when any test fails or a process crashes; the failing lines are printed.
//
// On macOS a test target is an .xctest bundle that `xcrun xctest` loads. On Windows there is no xcrun: a test target
// is a program of its own, <target>-test-runner.exe, that takes the classes to run and needs the toolchain's XCTest
// library on its search path. Everything else (the split, the times, the report) is the same.
import { spawn, spawnSync } from 'node:child_process'
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { cpus } from 'node:os'
import { basename, delimiter, join } from 'node:path'

const args = process.argv.slice(2)
const optimized = args.includes('-O')
const after = name => { const at = args.indexOf(name); return at < 0 ? undefined : args[at + 1] }
const only = after('--only')?.split(','), log = after('--log')
const extra = optimized ? ['--scratch-path', '.build-o', '-Xswiftc', '-O'] : []
const started = Date.now()
const run = (command, argv) => spawnSync(command, argv, { encoding: 'utf8', maxBuffer: 1 << 28 })
const windows = process.platform === 'win32'

if (!args.includes('--skip-build')) {
  const build = spawnSync('swift', ['build', '--build-tests', ...extra], { stdio: 'inherit' })
  if (build.status !== 0) process.exit(build.status ?? 1)
}
const built = Date.now()
const bin = run('swift', ['build', '--show-bin-path', ...extra]).stdout.trim()
const listed = run('swift', ['test', '--skip-build', '--list-tests', ...extra]).stdout.split(/\r?\n/).filter(Boolean)
  .filter(line => !only || only.includes(line.slice(0, line.indexOf('.'))))

// "Module.Class/testName" → classes per bundle.
const classes = new Map()
for (const line of listed) {
  const [owner] = line.split('/')
  const module = owner.slice(0, owner.indexOf('.'))
  const bundle = [module, module.replaceAll('_', '-')]
    .map(name => join(bin, windows ? `${name}-test-runner.exe` : `${name}.xctest`)).find(existsSync)
  if (!bundle) { console.error(`no bundle for ${line}`); process.exit(1) }
  const entry = classes.get(owner) ?? { owner, bundle, tests: 0 }
  entry.tests++
  classes.set(owner, entry)
}
const timesFile = join(bin, '..', '..', 'swift-test-times.json')
let times = {}
try { times = JSON.parse(readFileSync(timesFile, 'utf8')) } catch {}
const weight = entry => times[entry.owner] ?? entry.tests * 0.02

// Longest first onto the lightest shard.
const shards = Array.from({ length: Math.max(1, cpus().length) }, () => ({ load: 0, classes: [] }))
for (const entry of [...classes.values()].sort((a, b) => weight(b) - weight(a))) {
  const shard = shards.reduce((a, b) => (b.load < a.load ? b : a))
  shard.load += weight(entry); shard.classes.push(entry)
}

// Windows: the runner finds XCTest.dll (and Testing.dll) by the search path, as it does under `swift test`. They are
// beside the SDK, in a folder for each processor; the build folder's name says which processor the tests are for.
const runnerEnvironment = () => {
  if (!process.env.SDKROOT) { console.error('SDKROOT is not set: open a new terminal after installing Swift'); process.exit(1) }
  const library = join(process.env.SDKROOT, '..', '..', 'Library')
  const folder = /aarch64|arm64/.test(bin) ? 'bin64a' : /i686/.test(bin) ? 'bin32' : 'bin64'
  const found = readdirSync(library).filter(name => /^(XCTest|Testing)-/.test(name)).sort()
    .map(name => join(library, name, 'usr', folder)).filter(existsSync)
  if (!found.some(path => existsSync(join(path, 'XCTest.dll')))) { console.error(`no XCTest.dll under ${library}`); process.exit(1) }
  const key = Object.keys(process.env).find(name => name.toLowerCase() === 'path') ?? 'Path'
  return { ...process.env, [key]: [...found, process.env[key]].join(delimiter) }
}
const environment = windows ? runnerEnvironment() : undefined
// Windows prints "Test Case 'Class.test' passed"; the report below reads "Test Case '-[Module.Class test]' passed".
const asOnMac = (text, bundle) => {
  const module = basename(bundle, '-test-runner.exe').replaceAll('-', '_')
  return text.replace(/^Test Case '([^'.\s]+)\.([^'\s]+)' /gm, (_, name, test) => `Test Case '-[${module}.${name} ${test}]' `)
}
const launch = (bundle, owners) => windows
  ? spawn(bundle, [owners.join(',')], { env: environment })
  : spawn('xcrun', ['xctest', '-XCTest', owners.join(','), bundle])

const results = await Promise.all(shards.filter(shard => shard.classes.length).map(async shard => {
  const byBundle = new Map()
  for (const entry of shard.classes) byBundle.set(entry.bundle, [...(byBundle.get(entry.bundle) ?? []), entry.owner])
  let output = '', failed = false, ended = ''
  for (const [bundle, owners] of byBundle) {
    const { text, code, signal } = await new Promise(resolve => {
      const child = launch(bundle, owners)
      let text = ''
      child.stdout.on('data', data => { text += data }); child.stderr.on('data', data => { text += data })
      child.on('close', (code, signal) => resolve({ text, code, signal }))
    })
    output += windows ? asOnMac(text, bundle) : text
    if (code !== 0) { failed = true; ended += `${text.trimEnd().split('\n').slice(-12).join('\n')}\n${basename(bundle)} ended with ${signal ?? `status ${code}`}\n` }
  }
  return { output, failed, ended }
}))

if (log) writeFileSync(log, results.map(result => result.output).join('\n'))
let passed = 0, failures = []
const seen = {}
for (const { output, failed, ended } of results) {
  const before = failures.length
  let current = '', open = ''
  // A crash ends the whole process: the tests that were to follow it did not run, and nothing else says so.
  const crashed = () => { if (open) failures.push(`${open}: error: started and never ended; the tests after it in its process did not run`) }
  for (const line of output.split(/\r?\n/)) {
    const start = line.match(/Test Case '-\[(\S+ \S+)\]' started/)
    if (start) { crashed(); current = start[1]; open = current }
    // A test reached the real desktop (Sources/ds-pad/LiveEvents.swift held the event back).
    if (line.startsWith('DS-LIVE-EVENT-UNDER-TEST')) failures.push(`${current}: ${line}`)
    const done = line.match(/Test Case '-\[(\S+) (\S+)\]' (passed|failed|skipped) \(([\d.]+) seconds\)/)
    if (done) {
      seen[done[1]] = (seen[done[1]] ?? 0) + Number(done[4])
      open = ''
      if (done[3] === 'failed') failures.push(line); else passed++
    } else if (/: error: /.test(line)) failures.push(line)
  }
  crashed()
  if (failed && (open || failures.length === before)) failures.push(ended)
}
writeFileSync(timesFile, JSON.stringify({ ...times, ...seen }))
const seconds = ms => (ms / 1000).toFixed(1)
console.log(`${passed} passed, ${failures.length} failed · build ${seconds(built - started)} s · tests ${seconds(Date.now() - built)} s · ${shards.length} processes`)
if (failures.length || results.some(result => result.failed)) {
  console.log(failures.join('\n'))
  process.exit(1)
}
