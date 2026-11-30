.pragma library

// Pure helpers for the printers plugin: validation, sanitizing of everything
// cups_ctl.py returns, labels, and notification diffing. Nothing here touches
// QML objects, so it can be unit-tested with plain Node.

var MAX_PRINTERS = 50
var MAX_JOBS = 100
var MAX_DISCOVERED = 50
var MAX_FILES = 20
var MAX_TEXT = 180
var MAX_JOB_ID = 2147483647

var TABS = ["queue", "printers", "setup"]
var QUEUE_NAME_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,126}$/
var URI_SCHEMES = [
  "ipp://", "ipps://", "dnssd://", "usb://", "socket://", "http://", "https://",
  "lpd://", "smb://", "hp://", "hpfax://", "serial://", "parallel://"
]
var ERROR_POLICIES = ["stop-printer", "retry-job", "abort-job"]
var MAINTENANCE_BACKENDS = ["cups-command", "escpx-raw", "hplip"]
// Maintenance action (as cups_ctl.py names it) -> capability flag it needs.
var MAINTENANCE_ACTIONS = {
  "clean-heads": "cleanHeads",
  "nozzle-check": "nozzleCheck",
  "print-alignment": "printAlignment",
  "set-alignment": "setAlignment",
  "report-levels": "reportLevels",
  "auto-configure": "autoConfigure"
}
var MAINTENANCE_CAPS = Object.keys(MAINTENANCE_ACTIONS).map(function(action) { return MAINTENANCE_ACTIONS[action] })
var OPTION_SLOTS = ["paperSize", "colorMode", "quality", "duplex"]

// Message shown after a helper command succeeds, keyed by action tag.
var ACTION_MESSAGES = {
  "set-default": "status.defaultSet",
  "enable": "status.enabled",
  "disable": "status.disabled",
  "accept": "status.accepting",
  "reject": "status.rejecting",
  "shared-on": "status.sharedOn",
  "shared-off": "status.sharedOff",
  "test-page": "status.testPageSent",
  "print-file": "status.fileSent",
  "set-option": "status.optionSaved",
  "update-printer": "status.detailsSaved",
  "add-printer": "status.printerAdded",
  "delete-printer": "status.printerDeleted",
  "cancel-job": "status.jobCanceled",
  "cancel-all": "status.jobsCanceled",
  "hold-job": "status.jobHeld",
  "release-job": "status.jobReleased",
  "restart-job": "status.jobRestarted",
  "move-job": "status.jobMoved",
  "set-server-setting": "status.serverUpdated",
  "clean-heads": "status.cleanHeads",
  "nozzle-check": "status.nozzleCheck",
  "print-alignment": "status.printAlignment",
  "set-alignment": "status.setAlignment",
  "report-levels": "status.reportLevels",
  "auto-configure": "status.autoConfigure",
  "start-cups": "status.cupsStarted",
  "restart-cups": "status.cupsRestarted"
}

var BACKEND_LABELS = {
  "cups-command": "maint.backendCups",
  "escpx-raw": "maint.backendEscpx",
  "hplip": "maint.backendHplip"
}

// ---------------------------------------------------------------------------
// Text and numbers
// ---------------------------------------------------------------------------

// Neutralizes untrusted text before it reaches any Text, tooltip or
// notification sink: strips control characters, swaps tag delimiters for
// look-alike quotes and breaks entities, so nothing can be promoted to rich
// text or fetch a remote resource.
function sanitizePlainText(value, maxLen) {
  var limit = (typeof maxLen === "number" && maxLen > 0) ? Math.floor(maxLen) : MAX_TEXT
  var text = String(value === undefined || value === null ? "" : value)
  text = text.replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ").trim()
  text = text.replace(/</g, "‹").replace(/>/g, "›")
  text = text.replace(/&(#?[A-Za-z0-9]+);/g, "&​$1;")
  if (text.length > limit) text = text.substring(0, Math.max(1, limit - 1)) + "…"
  return text
}

// Arguments to omarchy-notification-send must also never look like a flag.
function sanitizeNotificationArg(value, maxLen) {
  var text = sanitizePlainText(value, maxLen || 160)
  if (text.charAt(0) === "-") text = "• " + text.replace(/^-+/, "").trim()
  return text
}

// Fills %1, %2… in one pass, so a value that itself contains "%2" is never
// substituted again (QString.arg chains would do that).
function fill(template) {
  var args = Array.prototype.slice.call(arguments, 1)
  return String(template).replace(/%(\d)/g, function(match, n) {
    var value = args[Number(n) - 1]
    return value === undefined ? match : String(value)
  })
}

function clampInt(value, fallback, minVal, maxVal) {
  var n = parseInt(String(value), 10)
  if (!isFinite(n)) n = fallback
  if (minVal !== undefined && n < minVal) n = minVal
  if (maxVal !== undefined && n > maxVal) n = maxVal
  return n
}

function jobId(value) {
  return clampInt(value, 0, 0, MAX_JOB_ID)
}

function isValidQueueName(name) {
  return QUEUE_NAME_RE.test(String(name || "").trim())
}

function isValidPrinterUri(uri) {
  var s = String(uri || "").trim()
  if (!s || s.length > 512 || /[\u0000-\u001f\u007f\s]/.test(s)) return false
  var low = s.toLowerCase()
  return URI_SCHEMES.some(function(scheme) { return low.indexOf(scheme) === 0 })
}

function sanitizeQueueName(raw) {
  var s = String(raw || "").trim().replace(/[^A-Za-z0-9._-]+/g, "-").replace(/-{2,}/g, "-").replace(/^[._-]+|[._-]+$/g, "")
  if (!s || !/^[A-Za-z0-9]/.test(s)) s = "Printer" + (s ? "-" + s : "")
  return s.substring(0, 64)
}

function sameData(a, b) {
  return JSON.stringify(a) === JSON.stringify(b)
}

// ---------------------------------------------------------------------------
// Parsing helper output
// ---------------------------------------------------------------------------

function parseObject(raw) {
  try {
    var data = JSON.parse(String(raw || ""))
    return data && typeof data === "object" && !Array.isArray(data) ? data : null
  } catch (e) {
    return null
  }
}

// Maps at most `max` items of an untrusted array, dropping null results.
function boundedList(raw, max, mapFn) {
  var out = []
  if (!Array.isArray(raw)) return out
  for (var i = 0; i < Math.min(raw.length, max); i++) {
    var item = mapFn(raw[i], i)
    if (item !== null && item !== undefined) out.push(item)
  }
  return out
}

function textList(raw, max, maxLen) {
  return boundedList(raw, max, function(item) { return sanitizePlainText(item, maxLen) || null })
}

function isObject(value) {
  return !!value && typeof value === "object"
}

function sanitizeOption(item) {
  if (!isObject(item)) return null
  var choices = textList(item.choices, 64, 128)
  if (choices.length === 0) return null
  var current = sanitizePlainText(item.current, 128)
  return {
    key: sanitizePlainText(item.key, 64),
    label: sanitizePlainText(item.label, 80),
    current: choices.indexOf(current) >= 0 ? current : choices[0],
    choices: choices
  }
}

function sanitizeOptions(raw) {
  var out = {}
  if (!isObject(raw)) return out
  OPTION_SLOTS.forEach(function(slot) {
    var option = sanitizeOption(raw[slot])
    if (option) out[slot] = option
  })
  return out
}

function sanitizeMarker(m, i) {
  if (!isObject(m)) return null
  var color = String(m.color || "")
  return {
    name: sanitizePlainText(m.name || ("Marker " + (i + 1)), 64),
    level: clampInt(m.level, -1, -3, 100),
    color: /^#[0-9A-Fa-f]{6}$/.test(color) ? color : "",
    type: sanitizePlainText(m.type || "", 40)
  }
}

function sanitizeMaintenance(raw) {
  var data = isObject(raw) ? raw : {}
  var out = { backend: MAINTENANCE_BACKENDS.indexOf(data.backend) >= 0 ? data.backend : "none" }
  MAINTENANCE_CAPS.forEach(function(cap) { out[cap] = data[cap] === true })
  return out
}

function sanitizePrinter(p) {
  if (!isObject(p) || !isValidQueueName(p.name)) return null
  var name = String(p.name).trim()
  return {
    name: name,
    info: sanitizePlainText(p.info || name, 140) || name,
    location: sanitizePlainText(p.location || "", 140),
    makeModel: sanitizePlainText(p.makeModel || "", 160),
    isDefault: p.isDefault === true,
    stateKey: sanitizePlainText(p.stateKey || "unknown", 24),
    stateMessage: sanitizePlainText(p.stateMessage || "", 180),
    stateReasons: textList(p.stateReasons, 10, 80),
    hasError: p.hasError === true,
    hasWarning: p.hasWarning === true,
    acceptingJobs: p.acceptingJobs !== false,
    shared: p.shared === true,
    errorPolicy: ERROR_POLICIES.indexOf(p.errorPolicy) >= 0 ? p.errorPolicy : "stop-printer",
    activeJobCount: clampInt(p.activeJobCount, 0, 0, 9999),
    markers: boundedList(p.markers, 12, sanitizeMarker),
    options: sanitizeOptions(p.options),
    maintenance: sanitizeMaintenance(p.maintenance)
  }
}

function sanitizeJob(j) {
  if (!isObject(j)) return null
  var id = jobId(j.id)
  if (id <= 0) return null
  return {
    id: id,
    title: sanitizePlainText(j.title || "", 140),
    printer: sanitizePlainText(j.printer || "", 128),
    stateKey: sanitizePlainText(j.stateKey || "unknown", 24),
    copies: clampInt(j.copies, 1, 1, 9999),
    sizeKb: clampInt(j.sizeKb, 0, 0, 10000000),
    createdAt: clampInt(j.createdAt, 0, 0, 4102444800),
    completedAt: clampInt(j.completedAt, 0, 0, 4102444800),
    isActive: j.isActive === true,
    canHold: j.canHold === true,
    canRelease: j.canRelease === true,
    canRestart: j.canRestart === true
  }
}

function parseStatus(raw) {
  var data = parseObject(raw)
  if (!data || data.ok !== true) return { ok: false, error: sanitizePlainText(data && data.error) }
  var srv = isObject(data.serverSettings) ? data.serverSettings : {}
  return {
    ok: true,
    statusOnly: data.statusOnly === true,
    cupsRunning: data.cupsRunning === true,
    systemConfigInstalled: data.systemConfigInstalled === true,
    defaultPrinter: sanitizePlainText(data.defaultPrinter || "", 128),
    printers: boundedList(data.printers, MAX_PRINTERS, sanitizePrinter),
    jobs: boundedList(data.jobs, MAX_JOBS, sanitizeJob),
    completedJobs: boundedList(data.completedJobs, MAX_JOBS, sanitizeJob),
    serverSettings: {
      sharePrinters: srv.sharePrinters === true,
      userCancelAny: srv.userCancelAny === true,
      webInterface: srv.webInterface !== false
    }
  }
}

// A status-only refresh skips the slow option lookup; keep the options the
// last full refresh found for each printer.
function carryOptions(prevPrinters, nextPrinters) {
  var previous = {}
  ;(prevPrinters || []).forEach(function(p) { previous[p.name] = p.options })
  return nextPrinters.map(function(p) {
    if (Object.keys(p.options).length > 0 || !previous[p.name]) return p
    var copy = Object.assign({}, p)
    copy.options = previous[p.name]
    return copy
  })
}

function sanitizeDevice(d) {
  if (!isObject(d) || !isValidPrinterUri(d.uri)) return null
  var uri = String(d.uri).trim()
  return {
    uri: uri,
    uriDisplay: sanitizePlainText(uri, 240),
    info: sanitizePlainText(d.info || d.makeModel || uri, 140),
    makeModel: sanitizePlainText(d.makeModel || d.info || "", 160),
    deviceClass: sanitizePlainText(d.deviceClass || "network", 32),
    driverless: d.driverless === true,
    alreadyConfigured: d.alreadyConfigured === true,
    suggestedName: sanitizeQueueName(d.suggestedName || d.info || "Printer")
  }
}

function parseDiscover(raw) {
  var data = parseObject(raw)
  if (!data || data.ok !== true) return { ok: false, error: sanitizePlainText(data && data.error), devices: [] }
  return { ok: true, error: "", devices: boundedList(data.devices, MAX_DISCOVERED, sanitizeDevice) }
}

function parseRecentFiles(raw) {
  var data = parseObject(raw)
  if (!data || data.ok !== true) return { ok: false, files: [] }
  return {
    ok: true,
    files: boundedList(data.files, MAX_FILES, function(f) {
      if (!isObject(f) || typeof f.path !== "string" || f.path.length > 4096) return null
      return {
        name: sanitizePlainText(f.name || "", 120),
        path: f.path,
        folder: sanitizePlainText(f.folder || "", 48),
        sizeKb: clampInt(f.sizeKb, 1, 1, 10000000)
      }
    })
  }
}

function parseActionResult(raw) {
  var data = parseObject(raw)
  return { ok: !!data && data.ok === true, error: sanitizePlainText(data && data.error) }
}

// ---------------------------------------------------------------------------
// Labels and lookups
// ---------------------------------------------------------------------------

function findPrimary(printers, defaultName) {
  if (!printers || printers.length === 0) return null
  for (var i = 0; i < printers.length; i++) {
    if (printers[i].name === defaultName || printers[i].isDefault) return printers[i]
  }
  return printers[0]
}

function printerLabel(printer) {
  return printer ? (printer.info || printer.name) : ""
}

function printerChoices(printers) {
  return (printers || []).map(function(p) { return { value: p.name, label: printerLabel(p) } })
}

function printerGlyph(printer) {
  if (printer && printer.hasError) return "󰐬"
  if (printer && printer.stateKey === "stopped") return "󰹝"
  return "󰐪"
}

function jobGlyph(job) {
  var key = job ? job.stateKey : ""
  if (key === "processing") return "󰐪"
  if (key === "held") return "󰏤"
  if (key === "aborted" || key === "stopped") return "󰗖"
  return "󰈙"
}

function printerStateLabel(printer, t) {
  if (!printer) return t("printers.state.unknown")
  if (!printer.acceptingJobs) return t("printers.state.rejecting")
  var known = ["printing", "stopped", "idle"]
  return t("printers.state." + (known.indexOf(printer.stateKey) >= 0 ? printer.stateKey : "unknown"))
}

function jobStateLabel(job, t) {
  return t("job.state." + (job && job.stateKey ? job.stateKey : "unknown"))
}

function formatSizeKb(kb, formatNumber, t) {
  var val = Number(kb) || 0
  if (val >= 1024) {
    var mb = val / 1024
    return fill(t("queue.sizeMb"), formatNumber(mb, mb < 10 ? 1 : 0))
  }
  return fill(t("queue.sizeKb"), formatNumber(Math.max(1, Math.round(val))))
}

var OPTION_LABELS = {
  colorMode: { color: "printers.option.color", rgb: "printers.option.color", cmyk: "printers.option.color",
               mono: "printers.option.mono", monochrome: "printers.option.mono", gray: "printers.option.mono", grayscale: "printers.option.mono" },
  duplex: { "one-sided": "printers.option.oneSided", none: "printers.option.oneSided", "false": "printers.option.oneSided",
            "two-sided-long-edge": "printers.option.twoSidedLong", duplexnotumble: "printers.option.twoSidedLong",
            "two-sided-short-edge": "printers.option.twoSidedShort", duplextumble: "printers.option.twoSidedShort" },
  quality: { "3": "printers.option.draft", "4": "printers.option.normal", "5": "printers.option.high",
             plain_normal: "printers.option.normal", normal: "printers.option.normal",
             plain_high: "printers.option.high", high: "printers.option.high" }
}
var PAPER_PREFIXES = [["iso_a3", "A3"], ["iso_a4", "A4"], ["iso_a5", "A5"], ["iso_a6", "A6"], ["na_letter", "Letter"], ["na_legal", "Legal"]]

function normalizeOptionLabel(slot, value, t) {
  var v = String(value || "")
  var low = v.toLowerCase()
  var key = OPTION_LABELS[slot] ? OPTION_LABELS[slot][low] : ""
  if (key) return t(key)
  if (slot === "quality" && low.indexOf("draft") !== -1) return t("printers.option.draft") + " (" + sanitizePlainText(v, 40) + ")"
  if (slot === "paperSize") {
    for (var i = 0; i < PAPER_PREFIXES.length; i++) {
      if (low.indexOf(PAPER_PREFIXES[i][0]) === 0) return PAPER_PREFIXES[i][1]
    }
  }
  return sanitizePlainText(v.replace(/_/g, " "), 48)
}

function buildBarTooltip(cupsRunning, primary, activeJobCount, t, tn, formatNumber) {
  if (!cupsRunning) return t("tooltip.cupsStopped")
  if (!primary) return t("tooltip.noPrinters")
  var label = sanitizePlainText(printerLabel(primary), 64)
  if (activeJobCount > 0) return sanitizePlainText(fill(tn("tooltip.activeJobs", activeJobCount), label, formatNumber(activeJobCount)), 160)
  if (primary.hasError) return sanitizePlainText(fill(t("tooltip.error"), label), 160)
  if (primary.stateKey === "stopped") return sanitizePlainText(fill(t("tooltip.paused"), label), 160)
  return sanitizePlainText(fill(t("tooltip.idle"), label), 160)
}

function actionMessage(tag, subject, extra, t) {
  var key = ACTION_MESSAGES[tag]
  return key ? sanitizePlainText(fill(t(key), subject, extra), 160) : ""
}

// ---------------------------------------------------------------------------
// Notifications
// ---------------------------------------------------------------------------

function notification(urgency, glyph, headline, body) {
  return {
    urgency: urgency,
    glyph: glyph,
    headline: sanitizeNotificationArg(headline, 80),
    body: sanitizeNotificationArg(body, 160)
  }
}

// Diffs two snapshots and describes what deserves a desktop notification:
// a job that left the queue (finished or failed) and a printer that newly
// needs attention. A job canceled by the user, or one no longer in the
// history, is not announced.
function detectNotificationEvents(prevJobs, nextJobs, completedJobs, prevPrinters, nextPrinters, t) {
  var events = []
  var stillActive = {}
  ;(nextJobs || []).forEach(function(j) { stillActive[j.id] = true })
  var finished = {}
  ;(completedJobs || []).forEach(function(j) { finished[j.id] = j })

  ;(prevJobs || []).forEach(function(job) {
    var done = finished[job.id]
    if (stillActive[job.id] || !done) return
    var title = sanitizePlainText(job.title || fill(t("queue.jobTitleFallback"), job.id), 80)
    var printer = sanitizePlainText(job.printer || t("plugin.title"), 64)
    if (done.stateKey === "aborted" || done.stateKey === "stopped") {
      events.push(notification("normal", "󰐬", t("notify.jobFailedTitle"), fill(t("notify.jobFailedBody"), title, printer)))
    } else if (done.stateKey === "completed") {
      events.push(notification("low", "󰐪", t("notify.jobCompletedTitle"), fill(t("notify.jobCompletedBody"), title, printer)))
    }
  })

  var hadError = {}
  ;(prevPrinters || []).forEach(function(p) { hadError[p.name] = p.hasError === true })
  ;(nextPrinters || []).forEach(function(p) {
    if (!p.hasError || hadError[p.name]) return
    var reason = p.stateMessage || (p.stateReasons && p.stateReasons.length > 0 ? p.stateReasons[0] : t("hero.attention"))
    events.push(notification("normal", "󰐬", t("notify.printerAlertTitle"),
      fill(t("notify.printerAlertBody"), sanitizePlainText(printerLabel(p), 64), sanitizePlainText(reason, 90))))
  })

  return events.slice(0, 3)
}
