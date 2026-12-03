/*
** VrmSolarForecast — Venus OS GUIv2 plugin.
**
** Main page. Registered by scripts/deploy.sh as:
**   * a navigation page (main navigation bar, gui-v2 >= v1.4.6), and
**   * a plugin settings page (Settings → Integrations → UI Plugins).
**
** Plugin API rules (gui-v2 .github/gui-plugins.md): import only
** Victron.GuiPlugins + Qt modules, and use PluginPage as the base type.
*/

import QtQuick
import Victron.GuiPlugins

PluginPage {
	id: root

	//% "Solar Forecast"
	title: qsTrId("vrmsolarforecast_page_title")

	// The day tabs are touch-only (MouseArea): nothing here takes the key
	// focus, so Up from the navigation bar must not enter the page.
	focusPolicy: Qt.NoFocus

	ForecastPanel {
		anchors.fill: parent
		anchors.margins: 12
	}
}
