const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { test } = require('node:test')
const vm = require('node:vm')

const plugins = `${__dirname}/../shell/plugins`
const read = (path) => readFileSync(`${plugins}/${path}`, 'utf8')
const load = (path) => {
  const context = vm.createContext({})
  vm.runInContext(read(path).replace(/^\.pragma library\s*$/m, ''), context)
  return context
}
const queueModule = load('services/updates/UpdateQueue.js')
const nix = load('menu/NixPackages.js')
const plain = (value) => JSON.parse(JSON.stringify(value))

function harness() {
  const h = { runs: [], notes: [], checks: 0, changes: 0 }
  h.q = queueModule.create({
    quote: nix.quote,
    repo: () => '/home/u/nixos-dotfiles',
    run: (argv) => h.runs.push(plain(argv)),
    notify: (argv) => h.notes.push(plain(argv)),
    check: () => { h.checks++ },
    changed: () => { h.changes++ }
  })
  return h
}

test('a job runs in the repo with no sudo, password prompt or nh', () => {
  const h = harness()
  h.q.enqueue("nix flake update 'home-manager'", 'home-manager')
  assert.deepEqual(h.runs, [['bash', '-c',
    "cd '/home/u/nixos-dotfiles' && nix flake update 'home-manager'"]])
  const text = h.runs[0].join(' ')
  assert.ok(!/sudo|nh |ghostty/.test(text))
})

test('pin bumps keep </dev/null so nothing reads a password', () => {
  const service = read('services/updates/Service.qml')
  assert.match(service, /<\/dev\/null/)
  assert.match(service, /bumpPinOnly\(pin\)[\s\S]*queue\.enqueue\(bumpCommand\(pin\), pin\.name\)/)
  assert.match(service, /updateInputOnly\(name\)[\s\S]*"nix flake update " \+ NixPackages\.quote\(name\)/)
})

test('jobs run one at a time, in order', () => {
  const h = harness()
  h.q.enqueue('a', 'A')
  h.q.enqueue('b', 'B')
  h.q.enqueue('c', 'C')
  assert.equal(h.runs.length, 1)
  assert.deepEqual(plain(h.q.labels()), ['A', 'B', 'C'])
  h.q.exited(0, '')
  assert.equal(h.runs.length, 2)
  assert.ok(h.runs[1][2].endsWith('&& b'))
  h.q.exited(0, '')
  assert.equal(h.runs.length, 3)
  h.q.exited(0, '')
  assert.equal(h.runs.length, 3)
  assert.deepEqual(plain(h.q.labels()), [])
  assert.ok(h.q.idle())
})

test('a failure notifies with the row name and the queue moves on', () => {
  const h = harness()
  h.q.enqueue('a', 'first')
  h.q.enqueue('b', 'second')
  h.q.exited(1, 'boom\n')
  assert.deepEqual(h.notes, [['send-notification', '--type', 'error', 'Update failed: first', 'boom']])
  assert.equal(h.runs.length, 2)
  h.q.exited(0, '')
  assert.equal(h.notes.length, 1)
  assert.ok(h.q.idle())
})

test('every exit checks again, and a check requested during a check runs after it', () => {
  const h = harness()
  h.q.enqueue('a', 'A')
  h.q.enqueue('b', 'B')
  h.q.exited(0, '')
  assert.equal(h.checks, 1)
  // Job B finishes while the check from A is still running.
  h.q.exited(0, '')
  assert.equal(h.checks, 1)
  h.q.checkFinished()
  assert.equal(h.checks, 2)
  h.q.checkFinished()
  assert.equal(h.checks, 2)
})

test('a rebuild waits for queued updates', () => {
  const h = harness()
  let rebuilt = 0
  h.q.enqueue('a', 'A')
  h.q.enqueue('b', 'B')
  h.q.whenIdle(() => { rebuilt++ })
  h.q.exited(0, '')
  assert.equal(rebuilt, 0)
  h.q.exited(1, 'x')
  assert.equal(rebuilt, 1)
  h.q.whenIdle(() => { rebuilt++ })
  assert.equal(rebuilt, 2)
})

test('busy labels let a row disable its button', () => {
  const h = harness()
  h.q.enqueue('a', 'A')
  assert.deepEqual(plain(h.q.labels()), ['A'])
  h.q.exited(0, '')
  assert.deepEqual(plain(h.q.labels()), [])
})

test('popup rows: two buttons, text anchored left of both, no close on update-only', () => {
  const group = read('bar/widgets/UpdateGroup.qml')
  assert.match(group, /tooltipText: "Update and rebuild"/)
  assert.match(group, /tooltipText: "Update only \(no rebuild\)"/)
  assert.match(group, /signal updateOnlyRequested\(var row\)/)
  assert.match(group, /anchors\.right: updateOnlyButton\.visible \? updateOnlyButton\.left : parent\.right/)
  assert.match(group, /anchors\.right: updateButton\.left/)
  assert.match(group, /Math\.max\(updateButton\.height, updateOnlyButton\.height\)/)
  assert.match(group, /elide: Text\.ElideRight/)

  const mango = read('bar/widgets/MangoFork.qml')
  const onlyLines = mango.split('\n').filter((l) => l.includes('onUpdateOnlyRequested'))
  assert.equal(onlyLines.length, 3)
  for (const l of onlyLines) assert.ok(!l.includes('close()'))
  const rebuildLines = mango.split('\n').filter((l) => l.includes('onUpdateRequested'))
  assert.equal(rebuildLines.length, 3)
  for (const l of rebuildLines) assert.ok(l.includes('root.close()'))
  // Nix tracked stays without buttons.
  assert.match(mango, /title: "Nix tracked"[\s\S]*?updatable: false/)
})

test('rebuild paths wait for the queue', () => {
  const service = read('services/updates/Service.qml')
  assert.match(service, /queue\.whenIdle\(function\(\) \{\s*Util\.execArgv\(NixPackages\.passwordThenRunArgv/)
  assert.match(service, /queue\.whenIdle\(function\(\) \{ Util\.execArgv\(NixPackages\.updateArgv/)
})
