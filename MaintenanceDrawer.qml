import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Per-printer maintenance drawer, opened from the printer's card: head
// cleaning, nozzle check, ink levels and the guided head alignment, for
// whatever the printer's driver supports.
Card {
  id: tab

  property var panel
  property var printer
  readonly property var service: panel.service
  readonly property var strings: panel.strings
  readonly property var caps: printer ? printer.maintenance : Model.sanitizeMaintenance(null)
  readonly property bool ready: !!printer && !service.actionBusy

  RowLayout {
    width: parent.width
    spacing: Style.space(8)

    PlainText {
      text: "󰖷"
      color: Commons.Color.accent
      font.pixelSize: Style.font.icon
    }

    PlainText {
      Layout.fillWidth: true
      text: strings.t("tabs.maintenance")
      font.pixelSize: Style.font.body
      font.bold: true
    }

    PlainText {
      visible: tab.caps.backend !== "none"
      text: Model.BACKEND_LABELS[tab.caps.backend] ? strings.t(Model.BACKEND_LABELS[tab.caps.backend]) : ""
      color: Commons.Color.accent
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  PlainText {
    visible: tab.caps.backend === "none"
    width: parent.width
    text: strings.t("maint.unsupported")
    muted: true
    wrapMode: Text.WordWrap
  }

  GridLayout {
    width: parent.width
    columns: 2
    columnSpacing: Style.space(8)
    rowSpacing: Style.space(8)

    Repeater {
      model: [
        { action: "nozzle-check", label: "maint.nozzleCheck", icon: "󰖌", shown: tab.caps.nozzleCheck },
        { action: "clean-heads", label: "maint.cleanHeads", icon: "󰃢", shown: tab.caps.cleanHeads },
        { action: "test-page", label: "queue.testPage", icon: "󰧮", shown: true },
        { action: "report-levels", label: "maint.reportLevels", icon: "󰑐", shown: tab.caps.reportLevels },
        { action: "auto-configure", label: "maint.autoConfigure", icon: "󰒓", shown: tab.caps.autoConfigure }
      ]

      ActionButton {
        required property var modelData
        Layout.fillWidth: true
        visible: modelData.shown
        iconText: modelData.icon
        text: strings.t(modelData.label)
        fontSize: Style.font.body
        iconSize: Style.font.icon
        verticalPadding: Style.space(8)
        enabled: tab.ready
        onClicked: panel.runMaintenance(tab.printer, modelData.action)
      }
    }
  }

  // Guided head alignment: print the sheet, then save the sharpest pattern.
  Card {
    visible: tab.caps.printAlignment
    width: parent.width

    RowLayout {
      width: parent.width
      spacing: Style.space(6)

      PlainText {
        text: "󰖷"
        color: Commons.Color.accent
        font.pixelSize: Style.font.icon
      }

      PlainText {
        Layout.fillWidth: true
        text: strings.t("maint.alignTitle")
        font.pixelSize: Style.font.body
        font.bold: true
      }
    }

    PlainText {
      width: parent.width
      text: strings.t(tab.caps.setAlignment ? "maint.alignHelp" : "maint.alignHelpPrintOnly")
      muted: true
      font.pixelSize: Style.font.caption
      wrapMode: Text.WordWrap
    }

    RowLayout {
      width: parent.width

      Stepper {
        id: passStepper
        label: strings.t("maint.alignPass")
        from: 1
        to: 4
      }

      Item { Layout.fillWidth: true }

      ActionButton {
        iconText: "󰐪"
        text: strings.t("maint.printAlignSheet")
        enabled: tab.ready
        onClicked: panel.runMaintenance(tab.printer, "print-alignment", passStepper.value)
      }
    }

    RowLayout {
      visible: tab.caps.setAlignment
      width: parent.width

      Stepper {
        id: patternStepper
        label: strings.t("maint.alignPattern")
        from: 1
        to: 15
        value: 7
      }

      Item { Layout.fillWidth: true }

      ActionButton {
        iconText: "󰄬"
        text: strings.t("maint.saveAlign")
        selected: true
        enabled: tab.ready
        onClicked: panel.runMaintenance(tab.printer, "set-alignment", passStepper.value, patternStepper.value)
      }
    }
  }
}
