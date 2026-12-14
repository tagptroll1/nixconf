import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "../../menu/NixPackages.js" as NixPackages
import "UpdateQueue.js" as UpdateQueue

// What in the repo is behind upstream (check.sh), shared so both bars show one
// result from one check. Updates go through the Packages menu's password
// prompt and background rebuild.
Item {
  id: root

  property var shell: null

  readonly property string dir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")

  // Rows as check.sh prints them.
  property var pins: []
  property var inputs: []
  // Inputs on master: listed, but left out of the count and of updateAll.
  property var masterInputs: []
  property var apps: []
  readonly property int count: pins.length + inputs.length + apps.length
  // Logged out, the API allows 60 requests an hour, so checks back off.
  property bool authed: true
  property bool checking: false
  property bool failed: false
  property real checkedAt: 0

  // Filled in by the nix build, as for the Packages menu.
  property var nixTarget: ({ repo: Quickshell.env("HOME") + "/nixos-dotfiles", flake: "", attr: "" })

  FileView {
    path: Quickshell.env("HOME") + "/.config/omarchy-nix.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var nix = JSON.parse(text() || "{}")
        if (nix.repo) root.nixTarget = { repo: nix.repo, flake: nix.flake || "", attr: nix.attr || "" }
      } catch (e) { }
    }
  }

  function refresh() {
    queue.requestCheck()
  }

  // A popup opened after an update should not wait an hour to drop the row.
  function refreshIfStale() {
    if (Date.now() - checkedAt > (authed ? 5 : 30) * 60 * 1000) refresh()
  }

  // The password waits on stdin for sudo; nothing before it may read it.
  function bumpCommand(pin) {
    var q = NixPackages.quote
    return "bash " + q(dir + "/bump-pin.sh") + " " + q(nixTarget.repo) + " "
      + q(pin.file) + " " + q(pin.new) + " </dev/null"
  }

  // Waits for queued update-only jobs, so the rebuild includes them and never
  // races them on flake.lock.
  function rebuildAfter(command, label) {
    queue.whenIdle(function() {
      Util.execArgv(NixPackages.passwordThenRunArgv(NixPackages.rebuildJob(nixTarget,
        { command: command, label: label })))
    })
  }

  function updatePin(pin) {
    rebuildAfter(bumpCommand(pin), "bump " + pin.name + " to " + pin.new)
  }

  function updateInput(name) {
    queue.whenIdle(function() { Util.execArgv(NixPackages.updateArgv(nixTarget, name)) })
  }

  // Update without rebuilding: the change is an uncommitted edit in the repo
  // (pin file or flake.lock), applied by the next rebuild. Jobs run one at a
  // time so two never write flake.lock together.
  // Names queued or running, for the rows' disabled state.
  property var busyNames: []

  readonly property var queue: UpdateQueue.create({
    quote: NixPackages.quote,
    repo: function() { return root.nixTarget.repo },
    run: function(argv) { onlyProc.command = argv; onlyProc.running = true },
    notify: function(argv) { Quickshell.execDetached(argv) },
    check: function() { checkProc.running = true },
    changed: function() { root.busyNames = root.queue ? root.queue.labels() : [] }
  })

  function bumpPinOnly(pin) {
    queue.enqueue(bumpCommand(pin), pin.name)
  }

  function updateInputOnly(name) {
    queue.enqueue("nix flake update " + NixPackages.quote(name), name)
  }

  Process {
    id: onlyProc
    stdout: StdioCollector { }
    stderr: StdioCollector { }
    onExited: function(code) { root.queue.exited(code, stderr.text) }
  }

  // Every pin and input in one rebuild. The first failure stops the chain, so
  // nothing builds half-updated; pins bumped before it stay bumped.
  function updateAll() {
    var steps = pins.map(bumpCommand)
    if (inputs.length > 0)
      steps.push("nix flake update " + inputs.map(function(i) { return NixPackages.quote(i.name) }).join(" "))
    if (steps.length > 0) rebuildAfter(steps.join(" && "), "update " + (pins.length + inputs.length) + " packages")
  }

  Timer {
    interval: (root.authed ? 1 : 3) * 60 * 60 * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Process {
    id: checkProc
    command: ["bash", root.dir + "/check.sh", root.nixTarget.repo]
    onRunningChanged: {
      root.checking = running
      if (!running) root.queue.checkFinished()
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var data = JSON.parse(text)
          root.pins = data.pins
          root.inputs = data.inputs.filter(function(i) { return !i.master })
          root.masterInputs = data.inputs.filter(function(i) { return i.master })
          root.authed = data.authed
          root.apps = data.apps
          root.failed = false
        } catch (e) {
          root.failed = true
        }
        root.checkedAt = Date.now()
      }
    }
  }
}
