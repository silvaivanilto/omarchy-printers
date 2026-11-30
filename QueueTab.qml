import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Tab 1: active jobs and history, the print-a-file drawer and the move picker.
Column {
  id: tab

  property var panel
  readonly property var service: panel.service
  readonly property var strings: panel.strings

  spacing: Style.space(10)

  function sendFile(path) {
    service.printFile(panel.printTargetPrinter, path, copiesStepper.value)
    pathField.text = ""
    panel.printDrawerOpen = false
  }

  RowLayout {
    width: parent.width
    spacing: Style.space(6)

    ActionButton {
      text: strings.t("queue.active")
      selected: !panel.showCompleted
      onClicked: panel.showCompleted = false
    }

    ActionButton {
      text: strings.t("queue.history")
      selected: panel.showCompleted
      onClicked: panel.showCompleted = true
    }

    Item { Layout.fillWidth: true }

    ActionButton {
      visible: service.printers.length > 0
      iconText: "󰈙"
      text: strings.t("queue.printFile")
      selected: panel.printDrawerOpen
      onClicked: {
        if (panel.printDrawerOpen) panel.printDrawerOpen = false
        else panel.openPrintDrawer()
      }
    }

    PanelActionButton {
      visible: !panel.showCompleted && service.activeJobCount > 0
      iconText: "󰗩"
      hoverColor: Commons.Color.urgent
      tooltipText: strings.t("queue.cancelAll")
      enabled: !service.actionBusy
      onClicked: panel.askConfirm("cancel-all")
    }
  }

  // Print a file
  Card {
    visible: panel.printDrawerOpen && service.printers.length > 0
    width: parent.width

    RowLayout {
      width: parent.width

      PlainText {
        Layout.fillWidth: true
        text: Model.fill(strings.t("printFile.targetPrinter"), Model.sanitizePlainText(panel.printTargetPrinter, 48))
        font.bold: true
      }

      PanelActionButton {
        iconText: "󰅖"
        tooltipText: strings.t("printFile.cancel")
        onClicked: panel.printDrawerOpen = false
      }
    }

    TrackedDropdown {
      panel: tab.panel
      trackKey: "printTarget"
      visible: service.printers.length > 1
      width: parent.width
      showLabel: false
      value: panel.printTargetPrinter
      options: Model.printerChoices(service.printers)
      onChanged: function(val) { panel.printTargetPrinter = val }
    }

    TrackedField {
      id: pathField
      panel: tab.panel
      trackKey: "filePath"
      width: parent.width
      placeholderText: strings.t("printFile.pathPlaceholder")
      onAccepted: if (text.trim() !== "") tab.sendFile(text.trim())
    }

    RowLayout {
      width: parent.width
      spacing: Style.space(8)

      Stepper {
        id: copiesStepper
        label: strings.t("printFile.copiesLabel")
        from: 1
        to: 99
      }

      Item { Layout.fillWidth: true }

      ActionButton {
        iconText: "󰐪"
        text: strings.t("printFile.send")
        selected: true
        enabled: !service.actionBusy && pathField.text.trim() !== ""
        onClicked: tab.sendFile(pathField.text.trim())
      }
    }

    PanelSeparator {}

    PanelSectionHeader {
      text: strings.t("printFile.recentFiles")
    }

    PlainText {
      visible: !service.loadingFiles && service.recentFiles.length === 0
      width: parent.width
      text: strings.t("printFile.noRecentFiles")
      muted: true
      font.pixelSize: Style.font.caption
      wrapMode: Text.WordWrap
    }

    Repeater {
      model: service.recentFiles

      ListSurface {
        required property var modelData
        width: parent.width
        bordered: false
        clickable: true
        hasCursor: hovered
        onClicked: pathField.text = modelData.path

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          PlainText {
            text: "󰈙"
            muted: true
            font.pixelSize: Style.font.iconSmall
          }

          ColumnLayout {
            Layout.fillWidth: true
            spacing: 1

            PlainText {
              Layout.fillWidth: true
              text: modelData.name
            }

            PlainText {
              Layout.fillWidth: true
              text: modelData.folder + " · " + Model.formatSizeKb(modelData.sizeKb, Commons.I18n.formatNumber, strings.t)
              muted: true
              font.pixelSize: Style.font.caption
            }
          }

          PanelActionButton {
            iconText: "󰐪"
            hoverColor: Commons.Color.accent
            tooltipText: strings.t("printFile.send")
            enabled: !service.actionBusy
            onClicked: tab.sendFile(modelData.path)
          }
        }
      }
    }
  }

  // Move a job to another printer
  Card {
    visible: panel.movingJobId > 0 && service.printers.length > 1
    width: parent.width

    RowLayout {
      width: parent.width

      PlainText {
        Layout.fillWidth: true
        text: Model.fill(strings.t("queue.moveTo"), Commons.I18n.formatNumber(panel.movingJobId))
        font.bold: true
      }

      PanelActionButton {
        iconText: "󰅖"
        onClicked: panel.movingJobId = 0
      }
    }

    Flow {
      width: parent.width
      spacing: Style.space(6)

      Repeater {
        model: service.printers

        ActionButton {
          required property var modelData
          text: Model.printerLabel(modelData)
          onClicked: {
            service.jobAction("move-job", panel.movingJobId, modelData.name)
            panel.movingJobId = 0
          }
        }
      }
    }
  }

  EmptyText {
    visible: panel.visibleJobs.length === 0
    width: parent.width
    text: strings.t(panel.showCompleted ? "queue.emptyHistory" : "queue.emptyActive")
  }

  Repeater {
    model: panel.visibleJobs

    ListSurface {
      id: row

      required property var modelData
      required property int index
      readonly property var job: modelData
      readonly property color stateColor: {
        if (job.stateKey === "processing") return Commons.Color.accent
        if (job.stateKey === "aborted" || job.stateKey === "stopped") return Commons.Color.urgent
        if (job.stateKey === "held") return Commons.Color.warning
        return Qt.darker(Commons.Color.foreground, 1.48)
      }

      width: tab.width
      hasCursor: panel.hasCursor("queue", index)
      onPointerEntered: panel.pointAt(index)

      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        PlainText {
          text: Model.jobGlyph(row.job)
          color: row.stateColor
          font.pixelSize: Style.font.icon
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.space(2)

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)

            PlainText {
              Layout.fillWidth: true
              text: row.job.title || Model.fill(strings.t("queue.jobTitleFallback"), Commons.I18n.formatNumber(row.job.id))
              font.pixelSize: Style.font.body
            }

            PlainText {
              text: Model.jobStateLabel(row.job, strings.t).toUpperCase()
              color: row.stateColor
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          PlainText {
            Layout.fillWidth: true
            muted: true
            font.pixelSize: Style.font.caption
            text: {
              var job = row.job
              var parts = ["#" + Commons.I18n.formatNumber(job.id)]
              if (job.printer) parts.push(job.printer)
              if (job.copies > 1) parts.push(Model.fill(strings.tn("queue.copies", job.copies), Commons.I18n.formatNumber(job.copies)))
              if (job.sizeKb > 0) parts.push(Model.formatSizeKb(job.sizeKb, Commons.I18n.formatNumber, strings.t))
              var when = panel.formatTimestamp(job.completedAt || job.createdAt)
              if (when) parts.push(when)
              return parts.join(" · ")
            }
          }
        }

        Row {
          spacing: Style.space(2)

          PanelActionButton {
            visible: row.job.canHold || row.job.canRelease
            iconText: row.job.canRelease ? "󰐊" : "󰏤"
            tooltipText: strings.t(row.job.canRelease ? "queue.releaseTooltip" : "queue.holdTooltip")
            enabled: !service.actionBusy
            onClicked: service.toggleJob(row.job)
          }

          PanelActionButton {
            visible: row.job.isActive && service.printers.length > 1
            iconText: "󰒗"
            tooltipText: strings.t("queue.moveTooltip")
            enabled: !service.actionBusy
            onClicked: panel.movingJobId = panel.movingJobId === row.job.id ? 0 : row.job.id
          }

          PanelActionButton {
            visible: row.job.canRestart
            iconText: "󰜉"
            hoverColor: Commons.Color.accent
            tooltipText: strings.t("queue.restartTooltip")
            enabled: !service.actionBusy
            onClicked: service.jobAction("restart-job", row.job.id)
          }

          PanelActionButton {
            visible: row.job.isActive
            iconText: "󰅖"
            hoverColor: Commons.Color.urgent
            tooltipText: strings.t("queue.cancelTooltip")
            enabled: !service.actionBusy
            onClicked: service.jobAction("cancel-job", row.job.id)
          }
        }
      }
    }
  }
}
