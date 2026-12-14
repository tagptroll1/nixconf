import QtQuick
import Quickshell.Io
import qs.Ui
import qs.Commons

// mangowm/mango releases that tagptroll1/mango main does not contain yet.
Panel {
  id: root
  moduleName: "omarchy.mango-fork"

  readonly property string api: "repos/mangowm/mango"
  readonly property string base: "tagptroll1:main"

  // Newest first: { tag, name, published, body, url, commits (newest first) }.
  property var releases: []
  property bool failed: false
  // Expanded releases and commit sublists, keyed by tag.
  property var openReleases: ({})
  property var openCommits: ({})
  readonly property var updates: bar?.shell?.firstPartyServiceFor("omarchy.updates") ?? null
  readonly property int updateCount: updates ? updates.count : 0
  readonly property int masterCount: updates ? updates.masterInputs.length : 0
  readonly property bool attention: failed || releases.length > 0 || updateCount > 0
  // CursorSurface wants hover state at the root, not read off each MouseArea.
  property string hoveredKey: ""

  // Every open starts collapsed.
  onOpenedChanged: {
    if (opened) {
      if (updates) updates.refreshIfStale()
    } else {
      openReleases = ({})
      openCommits = ({})
    }
  }

  function toggled(map, key) {
    var copy = Object.assign({}, map)
    copy[key] = !copy[key]
    return copy
  }

  // A release is new when its tag commit is among the upstream commits the
  // fork lacks; it owns the commits since the previous new release.
  function newReleases(compare, list, tags) {
    var tagSha = {}
    tags.forEach(function(t) { tagSha[t.name] = t.commit.sha })
    var at = {}
    compare.commits.forEach(function(c, i) { at[c.sha] = i })

    var found = list
      .filter(function(r) { return !r.draft && at[tagSha[r.tag_name]] !== undefined })
      .sort(function(a, b) { return at[tagSha[a.tag_name]] - at[tagSha[b.tag_name]] })

    var out = []
    var start = 0
    found.forEach(function(r) {
      var end = at[tagSha[r.tag_name]] + 1
      out.push({
        tag: r.tag_name,
        name: r.name || r.tag_name,
        published: String(r.published_at || "").slice(0, 10),
        body: r.body || "",
        url: r.html_url,
        commits: compare.commits.slice(start, end).reverse()
      })
      start = end
    })
    return out.reverse()
  }

  // Logged-in gh gets 5000 GitHub API requests an hour; plain curl gets 60,
  // shared by both monitors and anything else on this IP.
  Timer {
    interval: 30 * 60 * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!fetchProc.running) fetchProc.running = true
  }

  Process {
    id: fetchProc
    command: ["bash", "-c",
      'if gh auth status >/dev/null 2>&1; then get() { timeout 10 gh api "$1"; };'
      + ' else get() { curl -fsS --max-time 10 "https://api.github.com/$1"; }; fi;'
      + ' c=$(get "$1/compare/$2...main") &&'
      + ' r=$(get "$1/releases?per_page=100") &&'
      + ' t=$(get "$1/tags?per_page=100") &&'
      + ' printf "[%s,%s,%s]" "$c" "$r" "$t"',
      "bash", root.api, root.base]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var data = JSON.parse(text)
          root.releases = root.newReleases(data[0], data[1], data[2])
          root.failed = false
        } catch (e) {
          root.failed = true
        }
      }
    }
    onExited: function(code) { if (code !== 0) root.failed = true }
  }

  // Master-only updates show the icon dimmed.
  visible: attention || masterCount > 0
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰑓"
    opacity: root.attention ? 1 : 0.5
    onPressed: function(b) { root.toggle() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(520))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(14)

        SectionTitle {
          visible: root.failed || root.releases.length > 0
          bar: root.bar
          title: "MangoWM Fork"
          subtitle: root.failed ? "Could not reach GitHub"
            : root.releases.length + (root.releases.length === 1 ? " release" : " releases")
              + " behind mangowm/mango"
        }

        ListView {
          visible: root.releases.length > 0
          width: parent.width
          height: Math.min(contentHeight, Style.space(440))
          interactive: contentHeight > height
          clip: true
          spacing: Style.space(2)
          boundsBehavior: Flickable.StopAtBounds
          model: root.releases

          delegate: Column {
            id: release
            required property var modelData
            readonly property bool expanded: root.openReleases[modelData.tag] === true
            readonly property bool commitsExpanded: root.openCommits[modelData.tag] === true
            width: ListView.view.width
            spacing: Style.space(2)

            RowButton {
              key: "release:" + release.modelData.tag
              label: (release.expanded ? "󰅀 " : "󰅂 ") + release.modelData.name
                + "  " + release.modelData.published
              trailing: goButton.width + Style.space(6)
              onActivated: root.openReleases = root.toggled(root.openReleases, release.modelData.tag)

              PanelActionButton {
                id: goButton
                anchors.right: parent.right
                anchors.rightMargin: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                iconText: "󰏌"
                tooltipText: "Go to release"
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                onClicked: {
                  root.close()
                  Util.execArgv(["xdg-open", release.modelData.url])
                }
              }
            }

            Text {
              visible: release.expanded && release.modelData.body !== ""
              x: Style.space(24)
              width: parent.width - x - Style.space(6)
              topPadding: Style.space(4)
              bottomPadding: Style.space(4)
              text: release.modelData.body
              textFormat: Text.MarkdownText
              wrapMode: Text.Wrap
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.body
            }

            RowButton {
              visible: release.expanded
              indent: Style.space(18)
              key: "commits:" + release.modelData.tag
              label: (release.commitsExpanded ? "󰅀 " : "󰅂 ") + release.modelData.commits.length
                + (release.modelData.commits.length === 1 ? " commit" : " commits")
              onActivated: root.openCommits = root.toggled(root.openCommits, release.modelData.tag)
            }

            Repeater {
              model: release.expanded && release.commitsExpanded ? release.modelData.commits : []

              delegate: RowButton {
                required property var modelData
                indent: Style.space(36)
                key: modelData.sha
                label: modelData.sha.slice(0, 7) + "  " + modelData.commit.message.split("\n")[0]
                onActivated: {
                  root.close()
                  Util.execArgv(["xdg-open", modelData.html_url])
                }
              }
            }
          }
        }

        // Packages behind upstream, from the shared updates service.
        Column {
          visible: root.updates !== null
          width: parent.width
          spacing: Style.space(2)

          PanelSeparator {
            visible: root.failed || root.releases.length > 0
            foreground: root.bar.foreground
          }

          Item {
            width: parent.width
            implicitHeight: Math.max(updatesTitle.implicitHeight, refreshButton.height)

            SectionTitle {
              id: updatesTitle
              anchors.left: parent.left
              anchors.right: refreshButton.left
              anchors.verticalCenter: parent.verticalCenter
              bar: root.bar
              title: "Nix Updates"
              subtitle: {
                var u = root.updates
                if (!u) return ""
                var parts = []
                if (u.failed) parts.push("Could not check")
                else if (root.updateCount > 0)
                  parts.push(root.updateCount + (root.updateCount === 1 ? " package" : " packages") + " behind upstream")
                if (u.checking) parts.push("checking…")
                return parts.join(" · ")
              }
            }

            PanelActionButton {
              id: refreshButton
              anchors.right: updateAllButton.visible ? updateAllButton.left : parent.right
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              enabled: root.updates !== null && !root.updates.checking
              opacity: enabled ? 1 : 0.4
              iconText: "󰑐"
              tooltipText: "Check again"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
              onClicked: root.updates.refresh()
            }

            // nixpkgs apps ride on the nixpkgs input, so pins and inputs are everything.
            PanelActionButton {
              id: updateAllButton
              visible: root.updates !== null && root.updates.pins.length + root.updates.inputs.length > 0
              anchors.right: parent.right
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰚰"
              tooltipText: "Update all and rebuild"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
              onClicked: {
                root.close()
                root.updates.updateAll()
              }
            }
          }

          UpdateGroup {
            bar: root.bar
            title: "Pinned builds"
            rows: root.updates ? root.updates.pins : []
            busyNames: root.updates ? root.updates.busyNames : []
            onUpdateRequested: function(row) { root.close(); root.updates.updatePin(row) }
            onUpdateOnlyRequested: function(row) { root.updates.bumpPinOnly(row) }
          }

          UpdateGroup {
            bar: root.bar
            title: "Flake inputs"
            rows: root.updates ? root.updates.inputs : []
            busyNames: root.updates ? root.updates.busyNames : []
            onUpdateRequested: function(row) { root.close(); root.updates.updateInput(row.name) }
            onUpdateOnlyRequested: function(row) { root.updates.updateInputOnly(row.name) }
          }

          // nixpkgs moves as one input, so these update through its row above.
          UpdateGroup {
            bar: root.bar
            title: "Nix tracked"
            rows: root.updates ? root.updates.apps : []
            updatable: false
          }

          // Updated only by hand: Update all would pull uncached master builds.
          UpdateGroup {
            bar: root.bar
            title: "Master tracked"
            rows: root.updates ? root.updates.masterInputs : []
            busyNames: root.updates ? root.updates.busyNames : []
            onUpdateRequested: function(row) { root.close(); root.updates.updateInput(row.name) }
            onUpdateOnlyRequested: function(row) { root.updates.updateInputOnly(row.name) }
          }
        }
      }
    }
  }

  component RowButton: CursorSurface {
    id: row
    property string key
    property string label
    property real indent: 0
    // Room kept free on the right for a button placed inside the row.
    property real trailing: 0
    signal activated()

    width: parent ? parent.width : 0
    implicitHeight: rowText.implicitHeight + Style.space(8)
    hasCursor: root.hoveredKey === key
    foreground: root.bar.foreground

    Text {
      id: rowText
      anchors.fill: parent
      anchors.leftMargin: Style.space(6) + row.indent
      anchors.rightMargin: Style.space(6) + row.trailing
      verticalAlignment: Text.AlignVCenter
      text: row.label
      color: root.bar.foreground
      font.family: root.bar.fontFamily
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onContainsMouseChanged: {
        if (containsMouse) root.hoveredKey = row.key
        else if (root.hoveredKey === row.key) root.hoveredKey = ""
      }
      onClicked: row.activated()
    }
  }
}
