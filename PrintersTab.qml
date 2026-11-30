import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Tab 2: one card per printer (default, pause, ink levels) with a
// maintenance drawer and an expandable drawer for its properties and default options.
Column {
  id: tab

  property var panel
  readonly property var service: panel.service
  readonly property var strings: panel.strings

  spacing: Style.space(10)

  PanelSectionHeader {
    text: strings.t("printers.section")
  }

  EmptyText {
    visible: service.printers.length === 0
    width: parent.width
    text: strings.t("printers.empty")
  }

  Repeater {
    model: service.printers

    Column {
      id: card

      required property var modelData
      required property int index
      readonly property var printer: modelData
      readonly property bool expanded: panel.expandedPrinter === printer.name
      readonly property bool maintenanceOpen: panel.maintenancePrinter === printer.name

      function toggleExpanded() {
        panel.expandedPrinter = expanded ? "" : printer.name
      }

      width: tab.width
      spacing: Style.space(6)

      ListSurface {
        width: parent.width
        clickable: true
        hasCursor: panel.hasCursor("printers", card.index)
        current: card.printer.isDefault
        onPointerEntered: panel.pointAt(card.index)
        onClicked: card.toggleExpanded()

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          PlainText {
            text: Model.printerGlyph(card.printer)
            font.pixelSize: Style.font.heading
            color: card.printer.hasError ? Commons.Color.urgent
              : card.printer.hasWarning ? Commons.Color.warning
              : card.printer.stateKey === "printing" ? Commons.Color.accent
              : Qt.darker(Commons.Color.foreground, card.printer.stateKey === "stopped" ? 1.48 : 1)
          }

          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(2)

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(6)

              PlainText {
                Layout.fillWidth: true
                text: Model.printerLabel(card.printer)
                font.pixelSize: Style.font.body
                font.bold: true
              }

              PlainText {
                visible: card.printer.isDefault
                text: strings.t("printers.defaultBadge").toUpperCase()
                color: Commons.Color.accent
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            PlainText {
              Layout.fillWidth: true
              color: card.printer.hasError ? Commons.Color.urgent : Qt.darker(Commons.Color.foreground, 1.48)
              font.pixelSize: Style.font.caption
              text: {
                var p = card.printer
                var parts = [Model.printerStateLabel(p, strings.t)]
                if (p.activeJobCount > 0) parts.push(Model.fill(strings.tn("hero.jobsBadge", p.activeJobCount), Commons.I18n.formatNumber(p.activeJobCount)))
                if (p.makeModel) parts.push(p.makeModel)
                return parts.join(" · ")
              }
            }

            PlainText {
              visible: text !== ""
              Layout.fillWidth: true
              text: card.printer.stateMessage || (card.printer.hasError ? card.printer.stateReasons.join(", ") : "")
              color: card.printer.hasError ? Commons.Color.urgent : Commons.Color.warning
              font.pixelSize: Style.font.caption
            }
          }

          PanelActionButton {
            iconText: card.printer.isDefault ? "󰓎" : "󰓒"
            foreground: card.printer.isDefault ? Commons.Color.accent : Commons.Color.foreground
            hoverColor: Commons.Color.accent
            tooltipText: strings.t(card.printer.isDefault ? "printers.isDefaultTooltip" : "printers.setDefaultTooltip")
            enabled: !service.actionBusy && !card.printer.isDefault
            onClicked: service.printerAction("set-default", card.printer.name)
          }

          PanelActionButton {
            iconText: card.printer.stateKey === "stopped" ? "󰐊" : "󰏤"
            tooltipText: strings.t(card.printer.stateKey === "stopped" ? "printers.resumeTooltip" : "printers.pauseTooltip")
            enabled: !service.actionBusy
            onClicked: service.togglePause(card.printer.name)
          }
        }

        // Ink and toner levels, when the driver reports them
        Repeater {
          model: card.printer.markers

          RowLayout {
            required property var modelData
            Layout.fillWidth: true
            spacing: Style.space(8)

            PlainText {
              Layout.preferredWidth: Style.space(90)
              text: modelData.name
              muted: true
              font.pixelSize: Style.font.caption
            }

            Rectangle {
              Layout.fillWidth: true
              height: Style.space(5)
              radius: height / 2
              color: Qt.alpha(Commons.Color.foreground, 0.14)

              Rectangle {
                width: modelData.level >= 0 ? Math.max(parent.height, parent.width * modelData.level / 100) : 0
                height: parent.height
                radius: height / 2
                color: modelData.color || Commons.Color.accent
              }
            }

            PlainText {
              text: modelData.level >= 0 ? Commons.I18n.formatNumber(modelData.level) + "%" : "—"
              muted: true
              font.pixelSize: Style.font.caption
            }
          }
        }

        Flow {
          Layout.fillWidth: true
          spacing: Style.space(6)

          ActionButton {
            iconText: "󰖷"
            text: strings.t("tabs.maintenance")
            selected: card.maintenanceOpen
            fontSize: Style.font.caption
            horizontalPadding: Style.space(7)
            verticalPadding: Style.space(3)
            onClicked: panel.toggleMaintenance(card.printer.name)
          }

          ActionButton {
            iconText: card.expanded ? "󰅃" : "󰘮"
            text: strings.t("printers.quickOptions")
            selected: card.expanded
            fontSize: Style.font.caption
            horizontalPadding: Style.space(7)
            verticalPadding: Style.space(3)
            onClicked: card.toggleExpanded()
          }
        }
      }

      MaintenanceDrawer {
        visible: card.maintenanceOpen
        width: parent.width
        panel: tab.panel
        printer: card.printer
      }

      // Properties drawer
      Card {
        visible: card.expanded
        width: parent.width

        // Fill the editable fields once per opening; polling must not
        // overwrite what the user is typing.
        onVisibleChanged: {
          if (!visible) return
          infoField.text = card.printer.info
          locationField.text = card.printer.location
        }

        SwitchRow {
          width: parent.width
          label: strings.t("printers.prop.accepting")
          checked: card.printer.acceptingJobs
          busy: service.actionBusy
          onToggled: service.printerAction(card.printer.acceptingJobs ? "reject" : "accept", card.printer.name)
        }

        SwitchRow {
          width: parent.width
          label: strings.t("printers.prop.shared")
          checked: card.printer.shared
          busy: service.actionBusy
          onToggled: service.setShared(card.printer.name, !card.printer.shared)
        }

        PanelSeparator {}

        Repeater {
          model: [
            { slot: "paperSize", label: "printers.prop.paperSize" },
            { slot: "colorMode", label: "printers.prop.colorMode" },
            { slot: "quality", label: "printers.prop.quality" },
            { slot: "duplex", label: "printers.prop.duplex" }
          ]

          TrackedDropdown {
            required property var modelData
            readonly property var option: card.printer.options[modelData.slot] || null

            panel: tab.panel
            trackKey: "option:" + card.printer.name + ":" + modelData.slot
            visible: !!option && option.choices.length > 1
            width: parent.width
            label: strings.t(modelData.label)
            value: option ? option.current : ""
            options: option ? option.choices.map(function(choice) {
              return { value: choice, label: Model.normalizeOptionLabel(modelData.slot, choice, strings.t) }
            }) : []
            onChanged: function(val) {
              if (option && val !== option.current) service.setOption(card.printer.name, option.key, val)
            }
          }
        }

        TrackedDropdown {
          panel: tab.panel
          trackKey: "errorPolicy:" + card.printer.name
          width: parent.width
          label: strings.t("printers.prop.errorPolicy")
          value: card.printer.errorPolicy
          options: [
            { value: "stop-printer", label: strings.t("printers.policy.stop") },
            { value: "retry-job", label: strings.t("printers.policy.retry") },
            { value: "abort-job", label: strings.t("printers.policy.abort") }
          ]
          onChanged: function(val) {
            if (val !== card.printer.errorPolicy) service.updateDetails(card.printer.name, null, null, val)
          }
        }

        PanelSeparator {}

        PlainText {
          text: strings.t("printers.prop.description")
          muted: true
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        TrackedField {
          id: infoField
          panel: tab.panel
          trackKey: "info:" + card.printer.name
          width: parent.width
        }

        PlainText {
          text: strings.t("printers.prop.location")
          muted: true
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        TrackedField {
          id: locationField
          panel: tab.panel
          trackKey: "location:" + card.printer.name
          width: parent.width
          placeholderText: strings.t("printers.prop.locationPlaceholder")
        }

        Flow {
          width: parent.width
          spacing: Style.space(6)

          ActionButton {
            iconText: "󰄬"
            text: strings.t("printers.prop.saveMeta")
            enabled: !service.actionBusy
            onClicked: service.updateDetails(card.printer.name, infoField.text, locationField.text, null)
          }

          ActionButton {
            iconText: "󰆴"
            text: strings.t("printers.prop.remove")
            foreground: Commons.Color.urgent
            accent: Commons.Color.urgent
            enabled: !service.actionBusy
            onClicked: panel.askConfirm("delete-printer", card.printer.name)
          }
        }
      }
    }
  }
}
