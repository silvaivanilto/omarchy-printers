import QtQuick
import qs.Ui

// A TextField that tells the panel while it has focus, so typed letters are
// not taken as panel shortcuts.
TextField {
  property var panel: null
  property string trackKey: ""

  onActiveFocusChanged: if (panel) panel.trackTextFocus(trackKey, activeFocus)
  Component.onDestruction: if (panel) panel.trackTextFocus(trackKey, false)
}
