import QtQuick
import Quickshell
import Quickshell.Io

// Async file search for the root launcher using fd.
// Emits one JSON object per line: {"path": "...", "dir": true|false}.
// NUL-delimited paths piped through bash/jq keep spaces and newlines intact,
// and each entry's type is known so folders get their own icon.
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
while IFS= read -r -d "" p; do
  if [[ -d $home/$p ]]; then d=true; else d=false; fi
  jq -cn --arg p "$home/$p" --argjson d "$d" \'{path:$p, dir:$d}\'
done
'

  Process {
    id: proc
    stdout: SplitParser {
      onRead: function(line) {
        var item
        try { item = JSON.parse(line) } catch (e) { return }
        if (!item || !item.path) return
        var next = finder.results.filter(function(r) { return r.path !== item.path })
        next.push(item)
        next.sort(function(a, b) { return (b.dir ? 1 : 0) - (a.dir ? 1 : 0) })
        next = next.slice(0, finder.limit)
        if (JSON.stringify(next) !== JSON.stringify(finder.results)) {
          finder.results = next
          finder.revision++
        }
      }
    }
    onStarted: if (finder.results.length) { finder.results = []; finder.revision++ }
    onExited: function(code) {
      if (code !== 0 && finder.results.length) { finder.results = []; finder.revision++ }
    }
  }
}
