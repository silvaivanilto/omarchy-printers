import QtQuick
import qs.Ui

// A Dropdown that tells the panel while its popup is open, so the panel's
// keyboard shortcuts step aside and let the popup take the keys.
Dropdown {
  id: dropdown

  property var panel: null
  property string trackKey: ""

  onPopupOpenChanged: if (panel) panel.trackDropdown(trackKey, popupOpen)
  Component.onDestruction: if (panel) panel.trackDropdown(trackKey, false)
}
