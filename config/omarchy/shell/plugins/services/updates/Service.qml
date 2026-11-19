import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "../../menu/NixPackages.js" as NixPackages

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
    if (!checkProc.running) checkProc.running = true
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

  function rebuildAfter(command, label) {
    Util.execArgv(NixPackages.passwordThenRunArgv(NixPackages.rebuildJob(nixTarget,
      { command: command, label: label })))
  }

  function updatePin(pin) {
    rebuildAfter(bumpCommand(pin), "bump " + pin.name + " to " + pin.new)
  }

  function updateInput(name) {
    Util.execArgv(NixPackages.updateArgv(nixTarget, name))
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
    onRunningChanged: root.checking = running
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
