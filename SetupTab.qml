import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui

// Tab 3: discover and add printers, add one by URI, CUPS server switches,
// the CUPS web interface and a CUPS restart.
Column {
  id: tab

  property var panel
  readonly property var service: panel.service
  readonly property var strings: panel.strings

  spacing: Style.space(12)

  function addManual() {
    service.addPrinter(nameField.text, uriField.text, nameField.text, "", true)
    nameField.text = ""
    uriField.text = ""
  }

  RowLayout {
    width: parent.width
    spacing: Style.space(8)

    PanelSectionHeader {
      Layout.fillWidth: true
      text: strings.t("setup.discoverSection")
    }

    ActionButton {
      iconText: service.discovering ? "󰑐" : "󰍉"
      iconSpinning: service.discovering
      text: strings.t(service.discovering ? "setup.scanning" : "setup.scan")
      enabled: !service.discovering
      onClicked: service.discoverPrinters()
    }
  }

  EmptyText {
    visible: !service.discovering && service.discoveredDevices.length === 0
    width: parent.width
    text: strings.t(service.hasScannedDevices ? "setup.noneFound" : "setup.noDiscovered")
  }

  Repeater {
    model: service.discoveredDevices

    ListSurface {
      id: row

      required property var modelData
      required property int index
      readonly property var device: modelData

      width: tab.width
      hasCursor: panel.hasCursor("setup", index)
      onPointerEntered: panel.pointAt(index)

      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        PlainText {
          text: row.device.driverless ? "󰨋" : "󰐪"
          muted: row.device.alreadyConfigured
          font.pixelSize: Style.font.icon
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.space(2)

          PlainText {
            Layout.fillWidth: true
            text: row.device.info
            font.bold: true
          }

          PlainText {
            Layout.fillWidth: true
            muted: true
            font.pixelSize: Style.font.caption
            text: {
              var kind = row.device.driverless ? "setup.driverless" : row.device.deviceClass === "direct" ? "setup.usb" : "setup.network"
              return strings.t(kind) + " · " + row.device.uriDisplay
            }
          }
        }

        PlainText {
          visible: row.device.alreadyConfigured
          text: strings.t("setup.configured").toUpperCase()
          muted: true
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        ActionButton {
          visible: !row.device.alreadyConfigured
          iconText: "󰐕"
          text: strings.t("setup.add")
          horizontalPadding: Style.space(8)
          enabled: !service.actionBusy
          onClicked: service.addPrinter(row.device.suggestedName, row.device.uri, row.device.info, row.device.makeModel, row.device.driverless)
        }
      }
    }
  }

  PanelSeparator {}

  PanelSectionHeader {
    text: strings.t("setup.manualSection")
  }

  TrackedField {
    id: nameField
    panel: tab.panel
    trackKey: "manualName"
    width: parent.width
    placeholderText: strings.t("setup.namePlaceholder")
  }

  TrackedField {
    id: uriField
    panel: tab.panel
    trackKey: "manualUri"
    width: parent.width
    placeholderText: strings.t("setup.uriPlaceholder")
    onAccepted: tab.addManual()
  }

  ActionButton {
    iconText: "󰐕"
    text: strings.t("setup.addManual")
    enabled: !service.actionBusy && nameField.text.trim() !== "" && uriField.text.trim() !== ""
    onClicked: tab.addManual()
  }

  PanelSeparator {}

  PanelSectionHeader {
    text: strings.t("setup.serverSection")
  }

  Repeater {
    model: [
      { key: "_share_printers", label: "setup.sharePrinters", field: "sharePrinters" },
      { key: "_user_cancel_any", label: "setup.userCancelAny", field: "userCancelAny" },
      { key: "WebInterface", label: "setup.webInterface", field: "webInterface" }
    ]

    SwitchRow {
      required property var modelData
      width: tab.width
      label: strings.t(modelData.label)
      checked: service.serverSettings[modelData.field] === true
      busy: service.actionBusy
      onToggled: service.setServerSetting(modelData.key, !checked)
    }
  }

  PanelSeparator {}

  PanelSectionHeader {
    text: strings.t("setup.toolsSection")
  }

  Flow {
    width: parent.width
    spacing: Style.space(6)

    ActionButton {
      iconText: "󰜇"
      text: strings.t("setup.openWeb")
      onClicked: service.openCupsWeb()
    }

    ActionButton {
      iconText: "󰜉"
      text: strings.t("cups.restartService")
      enabled: !service.actionBusy
      onClicked: service.cupsService("restart-cups")
    }
  }
}
