.pragma library

// Update-only jobs (no sudo, no rebuild): one runs at a time so two never write
// flake.lock together. The change is an uncommitted edit in the repo, applied
// by the next rebuild. Kept free of QML types so tests can run it.
//
// deps: quote(s), repo() -> path, run(argv), notify(argv), check() starts the
// update check, changed() after the busy labels change.
function create(deps) {
  var pending = []
  var running = null
  var waiting = []
  var checking = false
  var checkAgain = false

  function labels() {
    var out = running ? [running.label] : []
    return out.concat(pending.map(function(j) { return j.label }))
  }

  function idle() { return running === null && pending.length === 0 }

  // The check may already have read the repo before this job wrote to it, so a
  // request during a check runs once more when it ends.
  function requestCheck() {
    if (checking) { checkAgain = true; return }
    checking = true
    deps.check()
  }

  function checkFinished() {
    checking = false
    if (checkAgain) { checkAgain = false; requestCheck() }
  }

  function pump() {
    if (running || pending.length === 0) return
    running = pending[0]
    pending = pending.slice(1)
    deps.run(["bash", "-c", "cd " + deps.quote(deps.repo()) + " && " + running.command])
    deps.changed()
  }

  function enqueue(command, label) {
    pending = pending.concat([{ command: command, label: label }])
    pump()
    deps.changed()
  }

  // Runs fn once every queued update has finished, so a rebuild sees them all.
  function whenIdle(fn) {
    if (idle()) fn()
    else waiting.push(fn)
  }

  function exited(code, stderr) {
    var job = running
    running = null
    if (code !== 0)
      deps.notify(["send-notification", "--type", "error", "Update failed: " + job.label,
        String(stderr || "").trim().slice(-300)])
    requestCheck()
    pump()
    if (idle()) {
      var fns = waiting
      waiting = []
      fns.forEach(function(fn) { fn() })
    }
    deps.changed()
  }

  return {
    enqueue: enqueue, exited: exited, whenIdle: whenIdle, labels: labels, idle: idle,
    requestCheck: requestCheck, checkFinished: checkFinished
  }
}
