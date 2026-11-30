import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Inset surface for drawers and grouped controls; children stack in a padded column.
BorderSurface {
  id: card

  default property alias content: column.data
  property real inset: Style.space(10)

  implicitHeight: column.implicitHeight + inset * 2
  color: Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent)
  borderSpec: Border.controlSpec("normal", Commons.Color.foreground, Commons.Color.accent)
  radius: Style.cornerRadius

  Column {
    id: column
    x: card.inset
    y: card.inset
    width: card.width - card.inset * 2
    spacing: Style.space(8)
  }
}
