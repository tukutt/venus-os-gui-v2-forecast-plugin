/*
** VrmSolarForecast — device sub-page.
**
** Optional entry under Settings → Devices → <PV inverter>, registered by
** scripts/deploy.sh when PV_INVERTER_PRODUCT_ID is set in .env. A device
** sub-page must derive from PluginDevicePage, so it cannot reuse
** VrmSolarForecast_Page.qml directly.
*/

import QtQuick
import Victron.GuiPlugins

PluginDevicePage {
	id: root

	//% "Solar Forecast"
	title: qsTrId("vrmsolarforecast_page_title")

	focusPolicy: Qt.NoFocus

	ForecastPanel {
		anchors.fill: parent
		anchors.margins: 12
	}
}
