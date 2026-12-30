import QtQuick
import Quickshell
import Quickshell.Io

// File results for the root launcher.
// - Recents come from Folio's XDG recently-used.xbel, decoded and capped.
// - Search uses fd to enumerate paths and fzf --filter for fuzzy ranking
//   (no regex surprises with characters like %).
// Emits one JSON object per line: {"path": "...", "dir": bool, "recent": bool}.
Item {
  id: finder

  property string home: ""
  property int limit: 8
  property var recents: []
  property var results: []
  property int revision: 0

  function refreshRecents() {
    var xbel = home ? home + "/.local/share/folio/recently-used.xbel" : ""
    if (!xbel) return
    recentsProc.command = ["python3", "-c", recentsScript, xbel, String(finder.limit)]
    recentsProc.running = true
  }

  function search(query) {
    var q = String(query || "").trim()
    debounce.query = q
    if (q.length < 2 || !home) {
      debounce.stop()
      proc.running = false
      var base = finder.recents.slice(0, finder.limit)
      if (JSON.stringify(base) !== JSON.stringify(finder.results)) {
        finder.results = base
        finder.revision++
      }
      return
    }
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

  // Folio's recently-used.xbel: file:// URIs, visited timestamps descending.
  readonly property string recentsScript: '
import json, os, sys
from urllib.parse import unquote, urlparse
import xml.etree.ElementTree as ET
path, limit = sys.argv[1], int(sys.argv[2])
out = []
try:
    root = ET.parse(path).getroot()
    for b in root.findall("bookmark"):
        href = b.get("href", "")
        u = urlparse(href)
        if u.scheme != "file":
            continue
        p = unquote(u.path)
        if not os.path.exists(p):
            continue
        out.append({"path": p, "dir": os.path.isdir(p), "recent": True})
        if len(out) >= limit:
            break
except Exception:
    pass
for item in out:
    print(json.dumps(item, ensure_ascii=False))
'

  readonly property string script: '
home=$1
limit=$2
query=$3
cd -- "$home" || exit 0
fd --hidden --no-ignore-vcs --exclude .git --exclude node_modules --exclude .cache \
  --exclude recently-used.xbel --print0 . 2>/dev/null |
fzf --read0 --print0 --filter="$query" --delimiter=/ --nth=-1 2>/dev/null |
tr "\\0" "\\n" |
head -n "$limit" |
while IFS= read -r p; do
  full="$home/${p#./}"
  [[ -n $p ]] || continue
  if [[ -d $full ]]; then d=true; else d=false; fi
  jq -cn --arg p "$full" --argjson d "$d" \'{path:$p, dir:$d}\'
done
'

  Process {
    id: recentsProc
    stdout: SplitParser {
      onRead: function(line) {
        var item
        try { item = JSON.parse(line) } catch (e) { return }
        if (!item || !item.path) return
        if (!finder.recents.some(function(r) { return r.path === item.path })) {
          finder.recents = finder.recents.concat([item])
          if (!debounce.query || debounce.query.trim().length < 2) {
            finder.results = finder.recents.slice(0, finder.limit)
            finder.revision++
          }
        }
      }
    }
  }

  Process {
    id: proc
    stdout: SplitParser {
      onRead: function(line) {
        var item
        try { item = JSON.parse(line) } catch (e) { return }
        if (!item || !item.path) return
        var next = finder.results.filter(function(r) { return r.path !== item.path })
        next.push(item)
        // Folders first, preserving fzf's fuzzy score order within each group.
        next.sort(function(a, b) { return (!!b.dir ? 1 : 0) - (!!a.dir ? 1 : 0) })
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

  onHomeChanged: if (home) refreshRecents()
  Component.onCompleted: if (home) refreshRecents()
}
