import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// Data layer: polls cups_ctl.py, keeps the CUPS snapshot, runs one action at
// a time and raises desktop notifications. The panel only reads these
// properties and calls the action functions.
Item {
  id: root

  property var settings: ({})
  property var strings: null
  property bool panelOpen: false

  // CUPS snapshot
  property bool initialized: false
  property bool cupsRunning: true
  property bool systemConfigInstalled: true
  property string defaultPrinter: ""
  property var printers: []
  property var jobs: []
  property var completedJobs: []
  property var serverSettings: ({ sharePrinters: false, userCancelAny: false, webInterface: true })
  property var discoveredDevices: []
  property bool hasScannedDevices: false
  property var recentFiles: []

  // Activity
  property bool refreshing: false
  property bool discovering: false
  property bool loadingFiles: false
  property bool actionBusy: false
  property string actionStatus: ""
  property string lastError: ""

  readonly property int activeJobCount: jobs.length
  readonly property int errorPrinterCount: printers.filter(function(p) { return p.hasError }).length
  readonly property bool allPaused: printers.length > 0 && printers.every(function(p) { return p.stateKey === "stopped" })
  readonly property var primaryPrinter: Model.findPrimary(printers, defaultPrinter)

  readonly property int refreshIntervalSec: Model.clampInt(setting("refreshIntervalSec", 15), 15, 0, 300)
  readonly property bool notifyEvents: setting("notifyEvents", true) !== false
  readonly property int maxHistoryJobs: Model.clampInt(setting("maxHistoryJobs", 20), 20, 5, 50)
  readonly property string helperPath: decodeURIComponent(String(Qt.resolvedUrl("cups_ctl.py")).replace(/^file:\/\//, ""))

  property var _pendingAction: null
  property int _queuedRefresh: 0 // 0 none, 1 status only, 2 full

  function setting(name, fallback) {
    var val = settings ? settings[name] : undefined
    return val === undefined || val === null ? fallback : val
  }

  function tr(key) {
    return strings ? strings.t(key) : key
  }

  function helper(args) {
    return ["python3", helperPath].concat(args)
  }

  function showStatus(text) {
    lastError = ""
    actionStatus = text
    statusClearTimer.restart()
  }

  function showError(text) {
    actionStatus = ""
    lastError = Model.sanitizePlainText(text || tr("error.actionFailed"), 180)
  }

  function printerByName(name) {
    return printers.find(function(p) { return p.name === name }) || null
  }

  // ---------------------------------------------------------------------------
  // Status polling
  // ---------------------------------------------------------------------------

  // A full refresh also reads each printer's options, which is slow on network
  // printers; the periodic polls skip it.
  function refresh(full) {
    if (statusProcess.running) {
      _queuedRefresh = Math.max(_queuedRefresh, full ? 2 : 1)
      return
    }
    refreshing = true
    var args = ["status", "--max-history", String(maxHistoryJobs)]
    if (!full) args.push("--status-only")
    statusProcess.command = helper(args)
    statusProcess.running = true
  }

  // Assigns only real changes, so list views keep their delegates (and any
  // open drawer, dropdown or text field) across polls.
  function assign(name, value) {
    if (!Model.sameData(root[name], value)) root[name] = value
  }

  function applyStatus(raw) {
    var parsed = Model.parseStatus(raw)
    if (!parsed.ok) {
      showError(parsed.error || tr("error.readFailed"))
      return
    }
    var nextPrinters = parsed.statusOnly ? Model.carryOptions(printers, parsed.printers) : parsed.printers

    if (initialized && notifyEvents && parsed.cupsRunning) {
      Model.detectNotificationEvents(jobs, parsed.jobs, parsed.completedJobs, printers, nextPrinters, tr)
        .forEach(function(ev) { notify(ev) })
    }

    cupsRunning = parsed.cupsRunning
    systemConfigInstalled = parsed.systemConfigInstalled
    defaultPrinter = parsed.defaultPrinter
    assign("printers", nextPrinters)
    assign("jobs", parsed.jobs)
    assign("completedJobs", parsed.completedJobs)
    assign("serverSettings", parsed.serverSettings)
    initialized = true
  }

  function notify(ev) {
    if (!ev.headline) return
    Quickshell.execDetached([
      "omarchy-notification-send",
      "--app-name", "Printers",
      "-g", ev.glyph,
      "-u", ev.urgency,
      ev.headline,
      ev.body,
      "--exec", "omarchy-shell", "omarchy-printers", "open"
    ])
  }

  function discoverPrinters() {
    if (discoverProcess.running) return
    discovering = true
    lastError = ""
    discoverProcess.command = helper(["discover", "--timeout", "4"])
    discoverProcess.running = true
  }

  function loadRecentFiles() {
    if (recentFilesProcess.running) return
    loadingFiles = true
    recentFilesProcess.command = helper(["recent-files", "--limit", "10"])
    recentFilesProcess.running = true
  }

  // ---------------------------------------------------------------------------
  // Actions (one at a time; each refreshes the snapshot when done)
  // ---------------------------------------------------------------------------

  function run(args, tag, subject, extra) {
    if (actionProcess.running) return
    actionBusy = true
    lastError = ""
    actionStatus = tr("status.working")
    _pendingAction = {
      tag: tag || args[0],
      subject: Model.sanitizePlainText(subject || "", 80),
      extra: Model.sanitizePlainText(extra || "", 80)
    }
    actionProcess.command = helper(args)
    actionProcess.running = true
  }

  // The named printer, or the default one when the name is empty.
  function targetPrinter(name) {
    if (name && Model.isValidQueueName(name)) return name
    return primaryPrinter ? primaryPrinter.name : ""
  }

  // set-default, enable, disable, accept, reject, delete-printer, test-page
  function printerAction(op, name) {
    var target = targetPrinter(name)
    if (target) run([op, target], op, target)
  }

  function togglePause(name) {
    var target = targetPrinter(name)
    var printer = printerByName(target)
    if (printer) printerAction(printer.stateKey === "stopped" ? "enable" : "disable", target)
  }

  function setShared(name, shared) {
    var target = targetPrinter(name)
    if (target) run(["set-shared", target, shared ? "true" : "false"], shared ? "shared-on" : "shared-off", target)
  }

  // cancel-job, hold-job, release-job, restart-job, move-job
  function jobAction(op, id, dest) {
    var jid = Model.jobId(id)
    if (jid <= 0) return
    var args = [op, String(jid)]
    if (op === "move-job") {
      if (!Model.isValidQueueName(dest)) return
      args.push(dest)
    }
    run(args, op, String(jid), dest)
  }

  // A job's primary action: hold it, release it, or print it again.
  function toggleJob(job) {
    if (!job) return
    if (job.canHold) jobAction("hold-job", job.id)
    else if (job.canRelease) jobAction("release-job", job.id)
    else if (job.canRestart) jobAction("restart-job", job.id)
  }

  function cancelAll(name) {
    var valid = !!name && Model.isValidQueueName(name)
    run(valid ? ["cancel-all", name] : ["cancel-all"], "cancel-all", valid ? name : "")
  }

  // clean-heads, nozzle-check, print-alignment, set-alignment, report-levels, auto-configure
  function maintenance(name, action, alignPass, alignValue) {
    var target = targetPrinter(name)
    if (!target) return
    var args = ["maintenance", target, action]
    var pass = ""
    if (action === "print-alignment") {
      args.push("--align-pass", String(Model.clampInt(alignPass, 0, 0, 4)))
    } else if (action === "set-alignment") {
      pass = String(Model.clampInt(alignPass, 1, 1, 4))
      args.push("--align-pass", pass, "--align-value", String(Model.clampInt(alignValue, 7, 1, 15)))
    }
    run(args, action, target, pass)
  }

  function printFile(name, path, copies) {
    var target = targetPrinter(name)
    var cleanPath = String(path || "").trim()
    if (!target || !cleanPath) {
      showError(tr("error.invalidFile"))
      return
    }
    var count = Model.clampInt(copies, 1, 1, 99)
    run(["print-file", target, cleanPath, "--copies", String(count)], "print-file", cleanPath.split("/").pop(), target)
  }

  function setOption(name, key, value) {
    var target = targetPrinter(name)
    if (target && key && value) run(["set-option", target, String(key), String(value)], "set-option", target)
  }

  // Pass null for any field that should stay as it is.
  function updateDetails(name, info, location, errorPolicy) {
    var target = targetPrinter(name)
    if (!target) return
    var args = ["update-printer", target]
    if (info !== null) args.push("--info", String(info))
    if (location !== null) args.push("--location", String(location))
    if (errorPolicy) args.push("--error-policy", String(errorPolicy))
    run(args, "update-printer", target)
  }

  function addPrinter(name, uri, info, makeModel, driverless) {
    var queue = String(name || "").trim()
    var address = String(uri || "").trim()
    if (!Model.isValidQueueName(queue) || !Model.isValidPrinterUri(address)) {
      showError(tr("error.invalidManualInput"))
      return
    }
    var args = ["add-printer", queue, address, "--info", String(info || queue)]
    if (makeModel) args.push("--make-model", String(makeModel))
    if (driverless) args.push("--driverless")
    if (printers.length === 0) args.push("--set-default")
    run(args, "add-printer", queue)
  }

  function setServerSetting(key, enabled) {
    run(["set-server-setting", String(key), enabled ? "true" : "false"])
  }

  function cupsService(op) {
    if (op === "start-cups" || op === "restart-cups") run([op])
  }

  function openSystemConfigPrinter() {
    Quickshell.execDetached(["uwsm-app", "--", "system-config-printer"])
  }

  function openCupsWeb() {
    Qt.openUrlExternally("http://localhost:631")
  }

  // ---------------------------------------------------------------------------
  // Timers and processes
  // ---------------------------------------------------------------------------

  // Live poll while the panel is open or something is printing.
  Timer {
    interval: 3000
    repeat: true
    running: root.panelOpen || root.activeJobCount > 0
    onTriggered: root.refresh(false)
  }

  // Background poll otherwise; refreshIntervalSec = 0 turns it off.
  Timer {
    interval: Math.max(5, root.refreshIntervalSec) * 1000
    repeat: true
    running: root.refreshIntervalSec > 0 && !root.panelOpen && root.activeJobCount === 0
    onTriggered: root.refresh(false)
  }

  Timer {
    id: statusClearTimer
    interval: 3200
    onTriggered: root.actionStatus = ""
  }

  Timer {
    id: postActionRefresh
    interval: 350
    onTriggered: root.refresh(true)
  }

  component Helper: Process {
    signal done(int code, string out, string err)
    stdout: StdioCollector { id: out; waitForEnd: true }
    stderr: StdioCollector { id: err; waitForEnd: true }
    onExited: function(code) { done(code, out.text, err.text) }
  }

  Helper {
    id: statusProcess
    onDone: function(code, out, err) {
      root.refreshing = false
      if (code === 0) root.applyStatus(out)
      else root.showError(Model.parseActionResult(out).error || Model.sanitizePlainText(err, 160) || root.tr("error.readFailed"))
      var queued = root._queuedRefresh
      root._queuedRefresh = 0
      if (queued > 0) root.refresh(queued === 2)
    }
  }

  Helper {
    id: discoverProcess
    onDone: function(code, out, err) {
      root.discovering = false
      root.hasScannedDevices = true
      var parsed = Model.parseDiscover(out)
      if (code === 0 && parsed.ok) root.discoveredDevices = parsed.devices
      else root.showError(parsed.error || Model.sanitizePlainText(err, 160))
    }
  }

  Helper {
    id: recentFilesProcess
    onDone: function(code, out) {
      root.loadingFiles = false
      var parsed = Model.parseRecentFiles(out)
      if (code === 0 && parsed.ok) root.recentFiles = parsed.files
    }
  }

  Helper {
    id: actionProcess
    onDone: function(code, out, err) {
      root.actionBusy = false
      var result = Model.parseActionResult(out)
      var action = root._pendingAction || { tag: "", subject: "", extra: "" }
      if (code === 0 && result.ok) {
        var message = Model.actionMessage(action.tag, action.subject, action.extra, root.tr)
        if (message) root.showStatus(message)
        else root.actionStatus = ""
        if (action.tag === "add-printer" || action.tag === "delete-printer") {
          root.hasScannedDevices = false
          root.discoveredDevices = []
        }
      } else {
        root.showError(result.error || Model.sanitizePlainText(err, 160))
      }
      postActionRefresh.restart()
    }
  }

  Component.onCompleted: refresh(false)
}
