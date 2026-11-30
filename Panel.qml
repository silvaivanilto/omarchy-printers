import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Bar icon plus the keyboard panel. The panel shell (header, tabs, keys,
// confirmation and IPC) lives here; each tab is its own file and reads the
// shared state through `panel`.
Panel {
  id: root
  moduleName: "omarchy-printers"
  ipcTarget: "omarchy-printers"
  manageIpc: false

  property alias service: serviceItem
  property alias strings: stringsItem

  // View state shared with the tabs
  property string activeTab: "queue"
  property bool showCompleted: setting("showCompletedJobs", false) === true
  property string expandedPrinter: ""
  property string maintenancePrinter: ""
  property bool printDrawerOpen: false
  property string printTargetPrinter: ""
  property int movingJobId: 0

  // Keyboard cursor (shared with pointer hover)
  property bool cursorActive: false
  property int selectedIndex: 0

  // Confirmation dialog
  property bool confirmOpen: false
  property string confirmAction: ""
  property string confirmTarget: ""

  // Popups and text fields that need the keys while they are active
  property string _openDropdownKey: ""
  property string _focusedInputKey: ""

  readonly property var visibleJobs: showCompleted ? service.completedJobs : service.jobs
  readonly property bool cupsAlert: !service.cupsRunning || service.errorPrinterCount > 0

  readonly property string barIcon: {
    if (!service.cupsRunning || (service.allPaused && service.errorPrinterCount === 0)) return "󰹝"
    return service.errorPrinterCount > 0 ? "󰐬" : "󰐪"
  }

  readonly property int currentListCount: {
    if (activeTab === "queue") return visibleJobs.length
    if (activeTab === "printers") return service.printers.length
    if (activeTab === "setup") return service.discoveredDevices.length
    return 0
  }

  readonly property var confirmMessages: ({
    "delete-printer": "confirm.deletePrinter",
    "cancel-all": "confirm.cancelAllGlobal",
    "clean-heads": "confirm.cleanHeads"
  })

  readonly property string confirmMessage: confirmAction
    ? Model.fill(strings.t(confirmMessages[confirmAction]), Model.sanitizePlainText(confirmTarget, 80))
    : ""

  // ---------------------------------------------------------------------------
  // State helpers used by the tabs
  // ---------------------------------------------------------------------------

  function hasCursor(tab, index) {
    return cursorActive && activeTab === tab && selectedIndex === index
  }

  function pointAt(index) {
    cursorActive = true
    selectedIndex = index
  }

  function trackDropdown(key, isOpen) {
    if (isOpen) _openDropdownKey = key
    else if (_openDropdownKey === key) _openDropdownKey = ""
  }

  function trackTextFocus(key, isFocused) {
    if (isFocused) _focusedInputKey = key
    else if (_focusedInputKey === key) _focusedInputKey = ""
  }

  function focusContent(target) {
    Qt.callLater(function() {
      var item = target || panel.loadedContent
      if (item) item.forceActiveFocus()
    })
  }

  function clampSelection() {
    selectedIndex = Math.max(0, Math.min(selectedIndex, currentListCount - 1))
  }

  function switchTab(tab) {
    if (Model.TABS.indexOf(tab) < 0) return
    activeTab = tab
    selectedIndex = 0
    cursorActive = false
    movingJobId = 0
    if (tab === "setup" && !service.hasScannedDevices && service.cupsRunning) service.discoverPrinters()
  }

  function cycleTab(delta) {
    var index = Math.max(0, Model.TABS.indexOf(activeTab))
    switchTab(Model.TABS[(index + delta + Model.TABS.length) % Model.TABS.length])
  }

  // Opens or closes a printer's maintenance drawer on the printers tab.
  function toggleMaintenance(printerName) {
    maintenancePrinter = maintenancePrinter === printerName ? "" : (printerName || "")
  }

  function openPrintDrawer() {
    printTargetPrinter = service.targetPrinter("")
    printDrawerOpen = true
    activeTab = "queue"
    service.loadRecentFiles()
  }

  function formatTimestamp(unixSec) {
    if (!unixSec || unixSec <= 0) return ""
    return new Date(unixSec * 1000).toLocaleString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat)
  }

  // Maintenance lives in a printer's drawer, so its shortcuts only act while
  // one is open on the printers tab.
  function maintenanceTarget() {
    return activeTab === "printers" && maintenancePrinter ? service.printerByName(maintenancePrinter) : null
  }

  // The printer the keyboard shortcuts act on.
  function focusedPrinter() {
    if (activeTab === "printers" && maintenancePrinter) return service.printerByName(maintenancePrinter)
    if (activeTab === "printers" && selectedIndex < service.printers.length) return service.printers[selectedIndex]
    return service.primaryPrinter
  }

  function selectedItem() {
    if (!cursorActive) return null
    if (activeTab === "queue") return visibleJobs[selectedIndex] || null
    if (activeTab === "printers") return service.printers[selectedIndex] || null
    if (activeTab === "setup") return service.discoveredDevices[selectedIndex] || null
    return null
  }

  function activateCurrent() {
    var item = selectedItem()
    if (!item) return
    if (activeTab === "queue") service.toggleJob(item)
    else if (activeTab === "printers") expandedPrinter = expandedPrinter === item.name ? "" : item.name
    else if (activeTab === "setup" && !item.alreadyConfigured) service.addPrinter(item.suggestedName, item.uri, item.info, item.makeModel, item.driverless)
  }

  function deleteCurrent() {
    var item = selectedItem()
    if (!item) return
    if (activeTab === "queue" && item.isActive) service.jobAction("cancel-job", item.id)
    else if (activeTab === "printers") askConfirm("delete-printer", item.name)
  }

  // The one path for maintenance, from buttons, shortcuts and IPC: the test
  // page, and the driver's commands when it supports them. Head cleaning uses
  // ink, so it asks first unless already confirmed.
  function runMaintenance(printer, action, alignPass, alignValue, confirmed) {
    if (!printer) return false
    if (action === "test-page") {
      service.printerAction("test-page", printer.name)
      return true
    }
    if (!printer.maintenance[Model.MAINTENANCE_ACTIONS[action]]) return false
    if (action === "clean-heads" && !confirmed) askConfirm(action, printer.name)
    else service.maintenance(printer.name, action, alignPass, alignValue)
    return true
  }

  // A command line call is already explicit, so it skips the confirmation.
  function maintenanceFromIpc(printerName, action, alignPass, alignValue) {
    var printer = service.printerByName(service.targetPrinter(printerName))
    return runMaintenance(printer, action, alignPass, alignValue, true) ? "ok" : "unsupported"
  }

  function askConfirm(action, target) {
    confirmAction = action
    confirmTarget = target || ""
    confirmOpen = true
    focusContent(panel.loadedContent ? panel.loadedContent.confirmOverlay : null)
  }

  function closeConfirm() {
    confirmOpen = false
    confirmAction = ""
    confirmTarget = ""
    focusContent()
  }

  function executeConfirm() {
    var action = confirmAction
    var target = confirmTarget
    closeConfirm()
    if (action === "delete-printer") {
      if (expandedPrinter === target) expandedPrinter = ""
      if (maintenancePrinter === target) maintenancePrinter = ""
      service.printerAction("delete-printer", target)
    } else if (action === "cancel-all") {
      service.cancelAll(target)
    } else if (action === "clean-heads") {
      runMaintenance(service.printerByName(target), action, 0, 0, true)
    }
  }

  // Esc closes the innermost open thing first.
  function stepBack() {
    if (printDrawerOpen) printDrawerOpen = false
    else if (movingJobId > 0) movingJobId = 0
    else if (maintenancePrinter !== "") maintenancePrinter = ""
    else if (expandedPrinter !== "") expandedPrinter = ""
    else close()
  }

  function handleTextKey(key) {
    var actions = {
      "r": function() { service.refresh(true) },
      "o": function() { service.openSystemConfigPrinter() },
      "t": function() { runMaintenance(maintenanceTarget(), "test-page") },
      "n": function() { runMaintenance(maintenanceTarget(), "nozzle-check") },
      "c": function() { runMaintenance(maintenanceTarget(), "clean-heads") },
      "p": function() { var p = focusedPrinter(); if (p) service.togglePause(p.name) },
      "a": function() { switchTab("setup"); service.discoverPrinters() }
    }
    var lower = String(key).toLowerCase()
    var tabIndex = parseInt(lower, 10) - 1
    if (actions[lower]) actions[lower]()
    else if (tabIndex >= 0 && tabIndex < Model.TABS.length) switchTab(Model.TABS[tabIndex])
  }

  onOpenedChanged: {
    cursorActive = false
    selectedIndex = 0
    movingJobId = 0
    confirmOpen = false
    if (opened) {
      // Land on the queue while something prints, otherwise on the printers.
      activeTab = service.activeJobCount > 0 ? "queue" : (service.printers.length > 0 ? "printers" : "setup")
      service.refresh(true)
      focusContent()
    } else {
      printDrawerOpen = false
      _openDropdownKey = ""
      _focusedInputKey = ""
    }
  }

  onVisibleJobsChanged: clampSelection()

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations {
    id: stringsItem
    directory: Qt.resolvedUrl("i18n")
  }

  Service {
    id: serviceItem
    settings: root.settings
    strings: stringsItem
    panelOpen: root.opened
  }

  Connections {
    target: serviceItem
    function onPrintersChanged() {
      root.clampSelection()
      if (root.expandedPrinter !== "" && !serviceItem.printerByName(root.expandedPrinter)) root.expandedPrinter = ""
    }
  }

  ShellIpc {
    target: root.ipcTarget

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function openTab(tab: string): void { root.open(); root.switchTab(tab) }
    function refresh(): string { serviceItem.refresh(true); return "ok" }
    function discover(): string { serviceItem.discoverPrinters(); return "ok" }
    function openApp(): string { serviceItem.openSystemConfigPrinter(); return "ok" }
    function setDefault(printer: string): string { serviceItem.printerAction("set-default", printer); return "ok" }
    function togglePause(printer: string): string { serviceItem.togglePause(printer); return "ok" }
    function cancelAll(printer: string): string { serviceItem.cancelAll(printer); return "ok" }
    // action: test-page, nozzle-check, clean-heads, report-levels or auto-configure.
    // An empty printer means the default one.
    function maintenance(action: string, printer: string): string { return root.maintenanceFromIpc(printer, action) }
    function printAlignment(printer: string, alignPass: string): string {
      return root.maintenanceFromIpc(printer, "print-alignment", alignPass)
    }
    function setAlignment(printer: string, alignPass: string, alignValue: string): string {
      return root.maintenanceFromIpc(printer, "set-alignment", alignPass, alignValue)
    }
    function status(): string {
      return JSON.stringify({
        cupsRunning: serviceItem.cupsRunning,
        defaultPrinter: serviceItem.defaultPrinter,
        printerCount: serviceItem.printers.length,
        activeJobCount: serviceItem.activeJobCount,
        errorPrinterCount: serviceItem.errorPrinterCount
      })
    }
  }

  TextMetrics {
    id: countMetrics
    font.family: Style.font.family
    font.pixelSize: Style.bar.iconFont
    text: button.labelText
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barIcon
    labelText: !(root.bar && root.bar.vertical) && service.activeJobCount > 0 ? Commons.I18n.formatNumber(service.activeJobCount) : ""
    slotSize: labelText !== "" ? Style.bar.iconSlot + Math.ceil(countMetrics.width) + Style.space(6) : Style.bar.iconSlot
    active: root.cupsAlert
    dimmed: !service.cupsRunning || (service.allPaused && service.activeJobCount === 0)
    tooltipText: Model.buildBarTooltip(service.cupsRunning, service.primaryPrinter, service.activeJobCount,
      function(k) { return strings.t(k) }, function(k, n) { return strings.tn(k, n) }, Commons.I18n.formatNumber)
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) service.refresh(true)
      else if (mouseButton === Qt.MiddleButton) service.openSystemConfigPrinter()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(480))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(640))

    content: PanelKeyCatcher {
      property alias confirmOverlay: confirmOverlay
      implicitHeight: Math.max(column.implicitHeight, root.confirmOpen ? Style.space(180) : 0)
      anchors.fill: parent
      blocked: root.confirmOpen || root._openDropdownKey !== "" || root._focusedInputKey !== ""

      onMoveRequested: function(dx, dy) {
        if (dx !== 0) root.cycleTab(dx)
        else if (!root.cursorActive) root.cursorActive = true
        else if (root.currentListCount > 0) root.selectedIndex = Math.max(0, Math.min(root.currentListCount - 1, root.selectedIndex + dy))
      }
      onActivateRequested: root.activateCurrent()
      onDeleteRequested: root.deleteCurrent()
      onCloseRequested: root.stepBack()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text) { root.handleTextKey(text) }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          x: 1
          width: Math.max(0, flick.width - 2)
          spacing: Style.space(12)

          PanelHero {
            width: parent.width
            title: strings.t("plugin.title")
            meta: {
              if (!service.cupsRunning) return strings.t("hero.cupsStopped")
              var printer = service.primaryPrinter
              if (!printer) return strings.t("hero.noPrinters")
              var state = service.errorPrinterCount > 0 ? "hero.attention"
                : service.activeJobCount > 0 ? "hero.printing"
                : printer.stateKey === "stopped" ? "hero.paused" : "hero.ready"
              return Model.sanitizePlainText(Model.printerLabel(printer), 42) + " · " + strings.t(state)
            }
            detail: service.activeJobCount > 0
              ? Model.fill(strings.tn("hero.jobsBadge", service.activeJobCount), Commons.I18n.formatNumber(service.activeJobCount))
              : ""
            iconOpacity: service.cupsRunning ? 1 : 0.55

            iconComponent: Component {
              PlainText {
                text: root.barIcon
                color: root.cupsAlert ? Commons.Color.urgent : Commons.Color.foreground
                font.pixelSize: Style.font.display
              }
            }

            trailingControl: Component {
              Row {
                spacing: Style.space(4)

                PanelActionButton {
                  iconText: "󰑐"
                  tooltipText: strings.t("hero.refreshTooltip")
                  enabled: !service.refreshing
                  onClicked: service.refresh(true)
                }

                PanelActionButton {
                  visible: service.systemConfigInstalled
                  iconText: "󰏌"
                  tooltipText: strings.t("hero.openAppTooltip")
                  onClicked: service.openSystemConfigPrinter()
                }
              }
            }
          }

          // Result of the last action, or its error
          PlainText {
            visible: text !== ""
            width: parent.width
            text: service.actionStatus || service.lastError
            color: service.actionStatus ? Commons.Color.accent : Commons.Color.urgent
            wrapMode: Text.WordWrap
          }

          Card {
            visible: !service.cupsRunning
            width: parent.width

            PlainText {
              width: parent.width
              text: strings.t("cups.stoppedTitle")
              color: Commons.Color.urgent
              font.pixelSize: Style.font.body
              font.bold: true
              wrapMode: Text.WordWrap
            }

            PlainText {
              width: parent.width
              text: strings.t("cups.stoppedHelp")
              muted: true
              wrapMode: Text.WordWrap
            }

            ActionButton {
              iconText: "󰐊"
              text: strings.t("cups.startService")
              enabled: !service.actionBusy
              onClicked: service.cupsService("start-cups")
            }
          }

          RowLayout {
            visible: service.cupsRunning
            width: parent.width
            spacing: Style.space(4)

            Repeater {
              model: [
                { tab: "queue", icon: "󰉹" },
                { tab: "printers", icon: "󰐪" },
                { tab: "setup", icon: "󰘮" }
              ]

              ActionButton {
                required property var modelData
                Layout.fillWidth: true
                iconText: modelData.icon
                text: strings.t("tabs." + modelData.tab)
                selected: root.activeTab === modelData.tab
                horizontalPadding: Style.space(6)
                verticalPadding: Style.space(5)
                onClicked: root.switchTab(modelData.tab)
              }
            }
          }

          PanelSeparator {
            visible: service.cupsRunning
          }

          QueueTab {
            panel: root
            visible: service.cupsRunning && root.activeTab === "queue"
            width: parent.width
          }

          PrintersTab {
            panel: root
            visible: service.cupsRunning && root.activeTab === "printers"
            width: parent.width
          }

          SetupTab {
            panel: root
            visible: service.cupsRunning && root.activeTab === "setup"
            width: parent.width
          }
        }
      }

      ConfirmDialog {
        id: confirmOverlay
        anchors.fill: parent
        opened: root.confirmOpen
        message: root.confirmMessage
        cancelText: strings.t("confirm.cancel")
        confirmText: strings.t("confirm.confirm")
        background: Commons.Color.popups.background
        focus: opened
        Keys.onPressed: function(event) { if (handleKey(event)) event.accepted = true }
        onCanceled: root.closeConfirm()
        onConfirmed: root.executeConfirm()
      }
    }
  }
}
