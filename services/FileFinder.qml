import QtQuick
import Quickshell
import Quickshell.Io

// Async file search for the root launcher using fd.
// Results come back as one JSON string per line (NUL-delimited paths piped
// through jq) so spaces, quotes and newlines in filenames survive intact.
Item {
  id: finder

  property string home: ""
  property int limit: 8
  property var results: []
  property int revision: 0

  function search(query) {
    var q = String(query || "").trim()
    if (q.length < 2 || !home) {
      debounce.stop()
      proc.running = false
      if (results.length) { results = []; revision++ }
      return
    }
    debounce.query = q
    debounce.restart()
  }

  function cancel() {
    debounce.stop()
    proc.running = false
  }

  Timer {
    id: debounce
    interval: 120
    property string query: ""
    onTriggered: {
      proc.command = ["bash", "-c", script, "omacast-files", home, String(finder.limit), debounce.query]
      proc.running = true
    }
  }

  readonly property string script: '
home=$1
limit=$2
query=$3
cd -- "$home" || exit 0
fd --hidden --no-ignore-vcs --exclude .git --exclude node_modules --exclude .cache \
  --print0 --max-results "$limit" -- "$query" 2>/dev/null |
jq -Rs \'split("\\u0000")[] | select(length > 0)\'
'

  Process {
    id: proc
    stdout: SplitParser {
      onRead: function(line) {
        var path = ""
        try { path = JSON.parse(line) } catch (e) { return }
        if (path && finder.results.indexOf(path) < 0) {
          finder.results = finder.results.concat([path])
          if (finder.results.length > finder.limit) finder.results = finder.results.slice(0, finder.limit)
          finder.revision++
        }
      }
    }
    onStarted: finder.results = []
    onExited: function(code) {
      if (code !== 0 && finder.results.length) { finder.results = []; finder.revision++ }
    }
  }
}
