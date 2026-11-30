import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons

// "Label  −  value  +" for a small bounded integer.
RowLayout {
  id: stepper

  property string label: ""
  property int from: 1
  property int to: 99
  property int value: from

  spacing: Style.space(6)

  PlainText {
    text: stepper.label
    muted: true
  }

  ActionButton {
    text: "−"
    horizontalPadding: Style.space(8)
    verticalPadding: Style.space(3)
    enabled: stepper.value > stepper.from
    onClicked: stepper.value--
  }

  PlainText {
    text: Commons.I18n.formatNumber(stepper.value)
    font.pixelSize: Style.font.body
    font.bold: true
  }

  ActionButton {
    text: "+"
    horizontalPadding: Style.space(8)
    verticalPadding: Style.space(3)
    enabled: stepper.value < stepper.to
    onClicked: stepper.value++
  }
}
