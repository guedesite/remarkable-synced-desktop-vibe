.pragma library

// ---------------------------------------------------------------- colours
// Terminal programs are mostly written for dark backgrounds. On paper, the
// "papier" mode flips the lightness of every colour and keeps its hue, so a
// light-grey text becomes dark grey and a dark-green diff line becomes light green.

var cache = {}

function hexToRgb(h) {
    return [parseInt(h.substr(1, 2), 16) / 255, parseInt(h.substr(3, 2), 16) / 255, parseInt(h.substr(5, 2), 16) / 255]
}
function rgbToHex(r, g, b) {
    function c(x) { var v = Math.round(Math.max(0, Math.min(1, x)) * 255).toString(16); return v.length < 2 ? "0" + v : v }
    return "#" + c(r) + c(g) + c(b)
}
function rgbToHsl(r, g, b) {
    var max = Math.max(r, g, b), min = Math.min(r, g, b), h = 0, s = 0, l = (max + min) / 2
    if (max !== min) {
        var d = max - min
        s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
        if (max === r) h = (g - b) / d + (g < b ? 6 : 0)
        else if (max === g) h = (b - r) / d + 2
        else h = (r - g) / d + 4
        h /= 6
    }
    return [h, s, l]
}
function hue2rgb(p, q, t) {
    if (t < 0) t += 1; if (t > 1) t -= 1
    if (t < 1 / 6) return p + (q - p) * 6 * t
    if (t < 1 / 2) return q
    if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6
    return p
}
function hslToHex(h, s, l) {
    if (s === 0) return rgbToHex(l, l, l)
    var q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
    return rgbToHex(hue2rgb(p, q, h + 1 / 3), hue2rgb(p, q, h), hue2rgb(p, q, h - 1 / 3))
}

// role: "fg" or "bg"; mode: "paper" | "raw" | "gray"
function termColor(hex, role, mode) {
    if (!hex) return role === "fg" ? "#000000" : ""
    var key = mode + role + hex
    var v = cache[key]
    if (v !== undefined) return v
    var rgb = hexToRgb(hex)
    var hsl = rgbToHsl(rgb[0], rgb[1], rgb[2])
    var l = hsl[2], s = hsl[1]
    if (mode === "paper" || mode === "gray") l = 1 - l
    if (role === "fg") {
        l = Math.min(l, mode === "raw" ? 0.55 : 0.42)   // text stays readable on white
        s = Math.min(1, s * 1.25)
    } else {
        l = Math.max(l, 0.72)                            // backgrounds stay light
    }
    if (mode === "gray") s = 0
    v = hslToHex(hsl[0], s, l)
    cache[key] = v
    return v
}

// ---------------------------------------------------------------- formatting
function size(n) {
    if (n === undefined || n === null) return ""
    if (n < 1024) return n + " o"
    if (n < 1024 * 1024) return (n / 1024).toFixed(n < 10240 ? 1 : 0) + " Ko"
    if (n < 1024 * 1024 * 1024) return (n / 1048576).toFixed(n < 10485760 ? 1 : 0) + " Mo"
    return (n / 1073741824).toFixed(1) + " Go"
}

function ago(ms) {
    if (!ms) return ""
    var d = (Date.now() - ms) / 1000
    if (d < 45) return "à l'instant"
    if (d < 3600) return "il y a " + Math.round(d / 60) + " min"
    if (d < 86400) return "il y a " + Math.round(d / 3600) + " h"
    if (d < 7 * 86400) return "il y a " + Math.round(d / 86400) + " j"
    return dateShort(ms)
}

var MONTHS = ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc."]
var DAYS = ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"]

function pad(n) { return n < 10 ? "0" + n : "" + n }
function hm(ms) { var d = new Date(ms); return pad(d.getHours()) + ":" + pad(d.getMinutes()) }
function dateShort(ms) { var d = new Date(ms); return d.getDate() + " " + MONTHS[d.getMonth()] }

function dayGroup(ms) {
    var d = new Date(ms), now = new Date()
    var start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
    if (ms >= start) return "Aujourd'hui"
    if (ms >= start - 86400000) return "Hier"
    if (ms >= start - 6 * 86400000) return DAYS[d.getDay()].charAt(0).toUpperCase() + DAYS[d.getDay()].slice(1)
    return d.getDate() + " " + MONTHS[d.getMonth()] + " " + d.getFullYear()
}

function base(p) {
    if (!p) return ""
    var s = p.replace(/[\\\/]+$/, "")
    var i = Math.max(s.lastIndexOf("\\"), s.lastIndexOf("/"))
    return i >= 0 ? s.substr(i + 1) || s : s
}
function dir(p) {
    var s = p.replace(/[\\\/]+$/, "")
    var i = Math.max(s.lastIndexOf("\\"), s.lastIndexOf("/"))
    return i > 0 ? s.substr(0, i) : s
}
function join(a, b) { return a.replace(/[\\]+$/, "") + "\\" + b }

// Shorter display of a Windows path: C:\Users\me\Desktop\git\x -> ~\Desktop\git\x
function shortPath(p) {
    if (!p) return ""
    return p.replace(/^[A-Za-z]:\\Users\\[^\\]+/, "~")
}

function ext(n) { var i = n.lastIndexOf("."); return i > 0 ? n.substr(i + 1).toLowerCase() : "" }

function fileIcon(e) {
    if (e.d) return "▰"
    var x = ext(e.n)
    if (x === "pdf") return "PDF"
    if (["png", "jpg", "jpeg", "gif", "webp", "bmp"].indexOf(x) >= 0) return "IMG"
    if (["md", "txt", "log"].indexOf(x) >= 0) return "TXT"
    if (["js", "ts", "tsx", "jsx", "py", "c", "h", "cpp", "rs", "go", "java", "cs", "json", "ps1", "sh", "qml", "html", "css"].indexOf(x) >= 0) return "</>"
    if (["zip", "7z", "rar", "gz", "tar"].indexOf(x) >= 0) return "ZIP"
    if (["exe", "msi", "bat", "cmd"].indexOf(x) >= 0) return "EXE"
    return "·"
}

function kindOf(name) {
    var x = ext(name)
    if (x === "pdf") return "pdf"
    if (["png", "jpg", "jpeg", "gif", "webp", "bmp"].indexOf(x) >= 0) return "image"
    if (x === "md" || x === "markdown") return "markdown"
    return "text"
}

function psQuote(s) { return "'" + String(s).replace(/'/g, "''") + "'" }

function statusLabel(s) {
    switch (s.status) {
    case "waiting": return "attend ta réponse"
    case "done": return "a terminé"
    case "busy": return "en cours"
    case "exited": return "fermé (" + s.exitCode + ")"
    default: return "inactif"
    }
}

// Markdown code blocks never wrap in Qt's renderer: on a tablet-wide page they
// would be cut at the right edge. Turn each code line into an inline code span
// that wraps, keeping indentation (non-breaking spaces) and line breaks.
function wrapCodeBlocks(md) {
    var out = [], inCode = false
    var lines = String(md || "").split(/\r?\n/)
    for (var i = 0; i < lines.length; i++) {
        var l = lines[i]
        if (/^\s*(```|~~~)/.test(l)) { inCode = !inCode; out.push(""); continue }
        if (!inCode) { out.push(l); continue }
        var m = l.match(/^(\s*)(.*)$/)
        var ind = m[1].replace(/\t/g, "    ").replace(/ /g, " ")
        var body = m[2].replace(/`/g, "ˋ")   // a backtick would end the span
        out.push(body ? ind + "`" + body + "`  " : "   ")   // two spaces = line break
    }
    return out.join("\n")
}

// ---------------------------------------------------------------- terminal rows
// A row comes as runs [column, text, fg, bg, flags]. For drawing, runs that
// look the same are joined: [column, text, colour, background, flags, cells].
// Fewer texts to draw is what makes scrolling quick on the tablet.
function styleRow(runs, mode) {
    var out = [], cur = null
    for (var i = 0; i < runs.length; i++) {
        var r = runs[i], f = r[4], inv = (f & 8) !== 0, wide = (f & 64) !== 0
        var fg = inv ? (r[3] ? termColor(r[3], "bg", mode) : "white")
                     : ((f & 16) && !r[2] ? "#666666" : termColor(r[2], "fg", mode))
        var bg = inv ? termColor(r[2], "fg", mode) : (r[3] ? termColor(r[3], "bg", mode) : "")
        var look = f & 39   // bold, italic, underline, strikeout
        var cells = wide ? 2 : r[1].length
        var blank = !bg && !(look & 36) && /^ *$/.test(r[1])
        if (cur && !wide && !cur[6] && cur[0] + cur[5] === r[0] && cur[3] === bg
                && (blank && !(cur[4] & 36) || cur[2] === fg && cur[4] === look)) {
            cur[1] += r[1]; cur[5] += cells
            continue
        }
        if (blank) { cur = null; continue }   // nothing to draw
        cur = [r[0], r[1], fg, bg, look, cells, wide]
        out.push(cur)
    }
    return out
}

function rowText(runs) {
    var s = ""
    for (var i = 0; i < runs.length; i++) { while (s.length < runs[i][0]) s += " "; s += runs[i][1] }
    return s
}
function rowWidth(runs) {
    if (!runs.length) return 0
    var r = runs[runs.length - 1]
    return r[0] + ((r[4] & 64) ? 2 : r[1].length)
}

// Cut a row wider than w into several rows of at most w columns. Lines drawn
// with box characters are shortened instead: folded, they would mean nothing.
function foldRow(runs, w) {
    var width = rowWidth(runs)
    if (width <= w) return [runs]
    var ruler = /^[\s─━═╌┄│┃╭╮╰╯┌┐└┘├┤┬┴┼▔▁_-]*$/.test(rowText(runs))
    var rows = [], i, r
    for (var y = 0; y * w < width; y++) rows.push([])
    for (i = 0; i < runs.length; i++) {
        r = runs[i]
        if (r[4] & 64) { rows[Math.floor(r[0] / w)].push([r[0] % w, r[1], r[2], r[3], r[4]]); continue }
        var x = r[0], t = r[1]
        while (t.length) {
            var room = w - x % w
            rows[Math.floor(x / w)].push([x % w, t.substr(0, room), r[2], r[3], r[4]])
            x += room; t = t.substr(room)
        }
    }
    if (ruler) return [rows[0]]
    // a frame's right border alone on its row, or blanks: nothing to read
    while (rows.length > 1 && /^[\s│┃|]*$/.test(rowText(rows[rows.length - 1]))) rows.pop()
    return rows
}
